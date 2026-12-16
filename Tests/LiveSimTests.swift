import XCTest
@testable import GameRoomLab

// MARK: - A tiny test-only live game

/// Seats take turns adding 1...3 to a shared total; whoever reaches 30 wins. A timeout skips the seat and gives it a
/// strike (reset by its own move); 3 consecutive strikes remove it; the last active seat wins.
/// (Test target only: GameCatalog never sees it, so the contract tests of real games are unaffected.)
enum LiveCountRules: GameRules {
    struct State: Codable, Equatable {
        var seats: Int
        var total = 0
        var turn = 0
        var strikes: [Int]
        var removed: [Bool]
        var winner: Int?
    }
    struct Move: Codable, Equatable {
        var n: Int
        var cl: Int?          // claimant: a timeout entered for the idle seat
    }
    static let target = 30

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seats: setup.seats, strikes: Array(repeating: 0, count: setup.seats), removed: Array(repeating: false, count: setup.seats))
    }
    static func validate(_ move: Move, by seat: Seat, in s: State) -> MoveCheck {
        guard s.winner == nil, s.turn == seat else { return .illegal("not your turn") }
        if let c = move.cl { return move.n == 0 && c >= 0 && c < s.seats && c != seat ? .ok : .illegal("bad timeout") }
        return (1...3).contains(move.n) ? .ok : .illegal("add 1 to 3")
    }
    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        if move.cl != nil {
            s.strikes[seat] += 1
            if s.strikes[seat] >= 3 { s.removed[seat] = true }
        } else {
            s.strikes[seat] = 0
            s.total += move.n
            if s.total >= target { s.winner = seat; return s }
        }
        let active = (0..<s.seats).filter { !s.removed[$0] }
        if active.count == 1 { s.winner = active[0]; return s }
        var next = seat
        repeat { next = (next + 1) % s.seats } while s.removed[next]
        s.turn = next
        return s
    }
    static func phase(of s: State) -> MatchPhase { s.winner.map { .finished(.win($0)) } ?? .turn(s.turn) }
    static func scoreboard(of s: State) -> Scoreboard {
        Scoreboard(lines: (0..<s.seats).map { .init(score: s.removed[$0] ? "out" : "\(s.strikes[$0])") }, status: "total \(s.total)")
    }
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move { Move(n: 1 + Int(rng.next() % 3)) }
    static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move? { Move(n: 0, cl: claimedBy) }
    static func isTimeout(_ move: Move) -> Bool { move.cl != nil }
}

private let liveCount = GameDescriptor(id: "live-count", name: "Live Count", tagline: "", category: .new, seats: 8,
                                       accent: 0x7FE0C2, isHidden: true, live: LivePlay(minSeats: 2, turnSeconds: 25))
private let T = 25_000
private let epoch = 1_800_000_000_000

// MARK: - Virtual devices + a lossy, reordering network

@MainActor final class SimTransport: MatchTransport {
    let id: String
    var skewMs: Int
    unowned let net: SimNet
    init(id: String, skewMs: Int, net: SimNet) { self.id = id; self.skewMs = skewMs; self.net = net }
    var localPlayerID: String { id }
    var conversationKey: String { "sim" }
    var countsRecords: Bool { false }
    var sendTitle: String { "Send" }
    var localProfileCode: String { PlayerProfile(avatar: nil, name: id).wire }
    var now: Date { Date(timeIntervalSince1970: Double(net.clock + skewMs) / 1000) }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { playerID }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}

@MainActor final class SimDevice {
    enum Policy: Equatable { case normal, idle, late(Int) }
    typealias R = LiveCountRules
    let index: Int
    let id: String
    let store: MatchStore
    let transport: SimTransport
    var policy: Policy = .normal
    var session: GameSession<R>?
    var actAt: Int?
    var planKey = ""
    var results: [LiveIntegration] = []

    init(index: Int, net: SimNet, skewMs: Int, suite: UserDefaults) {
        self.index = index
        id = "dev\(index)"
        store = MatchStore(defaults: suite, prefix: "sim.\(net.tag).\(index).")
        store.reset()
        transport = SimTransport(id: id, skewMs: skewMs, net: net)
    }

    var nowMs: Int { transport.net.clock + transport.skewMs }

    func receive(_ url: URL) {
        switch LiveLobby.kind(of: url) {
        case .lobby?:
            _ = LiveLobbyFlow.receive(url, descriptor: liveCount, store: store)
        case .match?:
            if let s = session { results.append(s.integrate(url)) }
            else {
                let s = GameSession<R>.make(.open(url), descriptor: liveCount, transport: transport, store: store)
                if s.problem == nil { session = s } else { results.append(.rejected(.badPacket("open \(String(describing: s.problem))"))) }
            }
        case nil:
            break
        }
    }

    /// Opening a bubble from the chat history (the transcript), like tapping it.
    func open(_ url: URL) {
        guard case .match? = LiveLobby.kind(of: url) else { receive(url); return }
        let s = GameSession<R>.make(.open(url), descriptor: liveCount, transport: transport, store: store)
        if s.problem == nil { session = s } else { results.append(.rejected(.badPacket("open \(String(describing: s.problem))"))) }
    }

    /// Acts when due: its own turn (after a think time), or a claim once it's due (after a short reaction time).
    func step(_ net: SimNet) {
        guard let s = session, s.problem == nil, s.localSeat != nil, !s.phase.isFinished, policy != .idle else { return }
        let key = "\(s.moveCount)|\(LiveChain<R>.lastTime(s.record))"
        if key != planKey { planKey = key; actAt = nil }
        let mine = s.isLocalTurn
        let claim = mine ? nil : s.canClaim()
        guard mine || claim != nil else { return }
        if actAt == nil {
            if mine, case .late(let by) = policy, let t = s.liveTurn() {
                actAt = GameSession<R>.epochMs(t.deadline) - transport.skewMs + by
            } else if mine {
                actAt = net.clock + (net.roll(10) == 0 ? net.range(23_000...29_000) : net.range(300...6_000))
            } else {
                actAt = net.clock + net.range(0...3_500)
            }
        }
        guard let at = actAt, net.clock >= at else { return }
        actAt = nil
        if let c = claim, c.endsMatch {
            guard s.submitClaim() != nil else { return }
        } else {
            guard let m = s.liveBotMove(), s.submitLive(m) != nil else { return }
        }
        net.send(from: self)
    }
}

@MainActor final class SimNet {
    static var counter = 0
    let tag: String
    var clock = epoch
    var rng: SeededRandom
    var devices: [SimDevice] = []
    var queue: [(at: Int, to: Int, url: URL)] = []
    var transcript: [URL] = []
    var dropRate: UInt64 = 0          // percent
    var delay: ClosedRange<Int> = 30...2_500

    init(seed: UInt64, devices n: Int, skew: Bool = true, suite: UserDefaults) {
        SimNet.counter += 1
        tag = "\(SimNet.counter)"
        rng = SeededRandom(seed: MatchSeed(seed), stream: 0x51)
        for i in 0..<n {
            let skewMs = skew ? range(-2_000...2_000) : 0
            devices.append(SimDevice(index: i, net: self, skewMs: skewMs, suite: suite))
        }
    }

    func roll(_ n: UInt64) -> UInt64 { rng.next() % n }
    func range(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(rng.next() % UInt64(r.upperBound - r.lowerBound + 1)) }

    func broadcast(from: Int, _ url: URL) {
        transcript.append(url)
        for d in devices where d.index != from {
            if dropRate > 0, roll(100) < dropRate { continue }   // not live-received (still in the chat history)
            queue.append((clock + range(delay), d.index, url))
        }
    }

    func send(from d: SimDevice) {
        guard let s = d.session, let url = try? MatchCodec.encode(s.record, finalState: s.current, senderID: d.id) else { return }
        s.markDelivered()
        broadcast(from: d.index, url)
    }

    /// Delivers everything due (random delays = reordering), lets every device act, advances 100 ms.
    func tick() {
        let due = queue.filter { $0.at <= clock }
        queue.removeAll { $0.at <= clock }
        for item in due { devices[item.to].receive(item.url) }
        for d in devices { d.step(self) }
        clock += 100
    }

    func flush() { while !queue.isEmpty { tick() } }

    func run(maxMs: Int = 3_600_000, until done: () -> Bool) {
        let end = clock + maxMs
        while clock < end, !done() { tick() }
    }

    /// Every device opens the whole chat history in a random order (convergence without live delivery).
    func sweep() {
        flush()
        for d in devices {
            var order = transcript
            for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            for url in order { d.open(url) }
        }
    }
}

// MARK: - Tests

@MainActor final class LiveSimTests: XCTestCase {
    private typealias R = LiveCountRules
    private let suite = UserDefaults(suiteName: "gr-tests-livesim")!

    // MARK: Lobby

    /// Host creates; `joiners` join at once (before seeing each other); optional late joiners join after the start.
    private func lobbyAndStart(_ net: SimNet, players: Int, late: Int = 0, file: StaticString = #filePath, line: UInt = #line) throws -> LiveLobby {
        let host = net.devices[0]
        let lobby = LiveLobbyFlow.create(liveCount, transport: host.transport, store: host.store, seed: MatchSeed(net.rng.next()))
        net.broadcast(from: 0, try lobby.url(senderID: host.id))
        net.flush()
        // Simultaneous joins: everyone merges + sends within the same 300 ms, before seeing the others.
        for d in net.devices[1..<players] {
            let base = d.store.liveLobby(match: lobby.matchID) ?? lobby
            let joined = LiveLobbyFlow.join(base, transport: d.transport, store: d.store)
            net.broadcast(from: d.index, try joined.url(senderID: d.id))
        }
        net.sweep()
        let lobbies = net.devices.compactMap { $0.store.liveLobby(match: lobby.matchID) }
        XCTAssertEqual(lobbies.count, net.devices.count, "every device has the lobby", file: file, line: line)
        for l in lobbies { XCTAssertEqual(l.members, lobbies[0].members, "lobby union converges", file: file, line: line) }
        let union = try XCTUnwrap(lobbies.first)
        XCTAssertEqual(union.members.count, players, file: file, line: line)
        XCTAssertEqual(union.members.first?.id, host.id, "host first", file: file, line: line)

        let start = try XCTUnwrap(GameSession<R>.startLive(union, descriptor: liveCount, transport: host.transport, store: host.store))
        XCTAssertEqual(start.record.players, union.members.map(\.id))
        XCTAssertNil(GameSession<R>.startLive(union, descriptor: liveCount, transport: host.transport, store: host.store), "starts once")
        host.session = start
        net.send(from: host)
        // Late joiners: join after the start (their packets are ignored by every started device).
        for d in net.devices[players..<(players + late)] {
            if let l = d.store.liveLobby(match: union.matchID) {
                let j = LiveLobbyFlow.join(l, transport: d.transport, store: d.store)
                net.broadcast(from: d.index, try j.url(senderID: d.id))
            }
        }
        return union
    }

    private func sameChain(_ a: MatchRecord<R>, _ b: MatchRecord<R>) -> Bool {
        a.players == b.players && a.moves == b.moves && a.times == b.times && a.startTime == b.startTime
    }

    /// Plays to the end and checks: everyone converges on one finished chain, nothing honest was rejected.
    private func simulate(players: Int, seed: UInt64, drop: UInt64, late: Int = 0, idle: [Int] = [], latePlayers: [Int] = [],
                          file: StaticString = #filePath, line: UInt = #line) throws -> (SimNet, MatchRecord<R>) {
        let net = SimNet(seed: seed, devices: players + late, suite: suite)
        net.dropRate = drop
        for i in idle { net.devices[i].policy = .idle }
        for i in latePlayers { net.devices[i].policy = .late(net.range(500...6_000)) }
        _ = try lobbyAndStart(net, players: players, late: late, file: file, line: line)
        // Play until every player's device is done, then everyone opens the chat history; repeat if the winning
        // chain (after the sweep) still had moves to make.
        for _ in 0..<8 {
            net.run(maxMs: 1_200_000) { net.queue.isEmpty && net.devices.allSatisfy { $0.index >= players || $0.session?.phase.isFinished == true } }
            net.sweep()
            if net.devices.allSatisfy({ $0.index >= players || $0.session?.phase.isFinished == true }) { break }
        }
        let chains = try net.devices.map { d -> MatchRecord<R> in
            let url = try XCTUnwrap(d.store.liveChainURL(match: net.devices[0].session!.record.matchID), file: file, line: line)
            return try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: liveCount).record
        }
        for (i, c) in chains.enumerated() {
            XCTAssertTrue(sameChain(c, chains[0]), "device \(i) converged (players \(players), seed \(seed))", file: file, line: line)
        }
        let final = chains[0]
        let states = try MatchEngine.replay(final, live: liveCount.live)
        XCTAssertTrue(R.phase(of: states.last!).isFinished, "match finished (players \(players), seed \(seed))", file: file, line: line)
        for d in net.devices {
            for r in d.results { if case .rejected(let e) = r { XCTFail("device \(d.index) rejected an honest packet: \(e)", file: file, line: line) } }
            if d.index >= players { XCTAssertNil(d.session?.localSeat, "late joiner \(d.index) spectates", file: file, line: line) }
        }
        XCTAssertEqual(final.players.count, players)
        return (net, final)
    }

    func testSimulated2358PlayersConverge() throws {
        var extended = 0, adopted = 0
        for (k, players) in [2, 3, 5, 8].enumerated() {
            for seed in 0..<UInt64(4) {
                let (net, final) = try simulate(players: players, seed: 1000 * UInt64(k + 1) + seed, drop: seed % 2 == 0 ? 15 : 0)
                XCTAssertGreaterThan(final.moves.count, 3)
                for d in net.devices {
                    for r in d.results {
                        if case .extended = r { extended += 1 }
                        if case .adopted = r { adopted += 1 }
                    }
                }
            }
        }
        XCTAssertGreaterThan(extended, 100, "auto-sent chains extend the receivers' chains")
        print("LIVE-SIM: extended \(extended), forks adopted \(adopted)")
    }

    func testLateJoinersSpectateAndIdlePlayersGetKicked() throws {
        let (net, final) = try simulate(players: 4, seed: 77, drop: 10, late: 2, idle: [2])
        let idle = try XCTUnwrap(final.players.firstIndex(of: "dev2"), "seat order = lobby order (skewed join times)")
        let state = try MatchEngine.replay(final, live: liveCount.live).last!
        XCTAssertTrue(state.removed[idle], "3 timeouts in a row remove the idle seat")
        XCTAssertNotEqual(R.phase(of: state).result, .win(idle))
        // Exactly 3 timeouts for the idle seat, each a full turn after the previous entry, claimed by another seat.
        let timeouts = final.moves.indices.filter { final.moves[$0].s == idle && R.isTimeout(final.moves[$0].m) }
        XCTAssertEqual(timeouts.count, 3)
        XCTAssertFalse(final.moves.contains { $0.s == idle && !R.isTimeout($0.m) }, "an idle device never moves")
        for i in timeouts {
            let prev = i == 0 ? final.startTime! : final.times[i - 1]
            XCTAssertGreaterThanOrEqual(final.times[i], prev + T)
            XCTAssertNotEqual(final.moves[i].m.cl, idle)
        }
        // Late joiners' lobby packets never changed the started devices' lobbies.
        let id = final.matchID
        XCTAssertEqual(net.devices[0].store.liveLobby(match: id)?.members.count, 4)
        XCTAssertNil(net.devices[4].session?.localSeat)
    }

    func testLatePlayersRaceClaimsAndEveryoneConverges() throws {
        for seed in 0..<UInt64(4) {
            _ = try simulate(players: 3 + Int(seed % 3), seed: 500 + seed, drop: 20, latePlayers: [1, 2])
        }
    }

    func testLastPlayerStandingWinsByClaim() throws {
        let (_, final) = try simulate(players: 2, seed: 9, drop: 0, idle: [1])
        let state = try MatchEngine.replay(final, live: liveCount.live).last!
        XCTAssertEqual(R.phase(of: state), .finished(.win(0)))
        XCTAssertTrue(state.removed[1])
        XCTAssertTrue(R.isTimeout(final.moves.last!.m), "the final claim alone ended the match")
    }

    // MARK: Claims, races, forgery (hand-driven)

    /// A started 2- or 3-seat match with no network (deliveries by hand). Devices 0.. = seats.
    private func handMatch(_ players: Int, seed: UInt64 = 3) throws -> (SimNet, MatchRecord<R>) {
        let net = SimNet(seed: seed, devices: players, skew: false, suite: suite)
        net.delay = 0...0
        for d in net.devices { d.policy = .idle }   // moves by hand only
        _ = try lobbyAndStart(net, players: players)
        net.flush()
        for d in net.devices { XCTAssertNotNil(d.session) }
        return (net, net.devices[0].session!.record)
    }

    private func url(_ d: SimDevice) throws -> URL {
        let s = try XCTUnwrap(d.session)
        return try MatchCodec.encode(s.record, finalState: s.current, senderID: d.id)
    }

    func testClaimChainTimesAndAvailability() throws {
        let (net, _) = try handMatch(3)
        let a = net.devices[0], b = net.devices[1], c = net.devices[2]
        XCTAssertNotNil(a.session?.submitLive(.init(n: 2)))
        b.receive(try url(a)); c.receive(try url(a))
        let s = try XCTUnwrap(c.session)
        let deadline = try XCTUnwrap(s.liveTurn())
        XCTAssertEqual(deadline.seat, 1)
        XCTAssertEqual(GameSession<R>.epochMs(deadline.deadline), LiveChain<R>.lastTime(s.record) + T)
        // Seat 2 may claim seat 1 at its deadline, not before; seat 0 needs seats 1 AND 2 to have had a full turn.
        net.clock = GameSession<R>.epochMs(deadline.deadline) - 1
        XCTAssertNil(s.canClaim())
        net.clock += 1
        let claim = try XCTUnwrap(s.canClaim())
        XCTAssertEqual(claim.skipped, [1])
        XCTAssertFalse(claim.endsMatch)
        XCTAssertNil(a.session?.canClaim(), "seat 0's chain [1, 2] isn't due yet")
        net.clock += T + 5_000
        let long = try XCTUnwrap(a.session?.canClaim())
        XCTAssertEqual(long.skipped, [1, 2])
        XCTAssertEqual(long.times[1] - long.times[0], T)
        XCTAssertEqual(long.times[1], net.clock - 1)
        XCTAssertNil(b.session?.canClaim(), "nobody claims their own timeout on their turn")
        // Submitting in claim mode = [timeouts..., move] in one go, the move timestamped now.
        let sub = try XCTUnwrap(s.submitLive(.init(n: 3)))
        XCTAssertEqual(sub.skipped, [1])
        XCTAssertEqual(sub.steps.count, 2)
        XCTAssertEqual(s.record.times.last, net.clock)
        XCTAssertEqual(s.record.moves.suffix(2).map(\.s), [1, 2])
        // The idle seat accepts my timeout claim for it (anyone may claim my timeout).
        XCTAssertEqual(b.session?.integrate(try url(c)), .extended(from: 1))
    }

    func testDoubleClaimsConverge() throws {
        let (net, _) = try handMatch(3)
        let a = net.devices[0], b = net.devices[1], c = net.devices[2]
        XCTAssertNotNil(a.session?.submitLive(.init(n: 1)))
        let u0 = try url(a)
        b.receive(u0); c.receive(u0)
        // Both seat 2 (claims seat 1) and seat 0 (claims seats 1 + 2) act without seeing each other.
        net.clock = LiveChain<R>.lastTime(a.session!.record) + 2 * T + 500
        XCTAssertNotNil(c.session?.submitLive(.init(n: 1)))
        XCTAssertNotNil(a.session?.submitLive(.init(n: 1)))
        let uc = try url(c), ua = try url(a)
        a.receive(uc); c.receive(ua); b.receive(ua); b.receive(uc)
        let ra = a.session!.record, rb = b.session!.record, rc = c.session!.record
        XCTAssertTrue(sameChain(ra, rc) && sameChain(rb, rc), "double claims: one fork wins everywhere")
    }

    func testLatePlayVersusClaimEarliestWins() throws {
        for lateFirst in [true, false] {
            let (net, _) = try handMatch(2)
            let a = net.devices[0], b = net.devices[1]
            XCTAssertNotNil(a.session?.submitLive(.init(n: 2)))
            b.receive(try url(a))
            let deadline = LiveChain<R>.lastTime(a.session!.record) + T
            // B plays late at deadline + 3 s; A claims B's timeout at deadline + 5 s (or the other way round).
            net.clock = deadline + (lateFirst ? 3_000 : 8_000)
            XCTAssertNotNil(b.session?.submitLive(.init(n: 3)), "a late play is still a valid move")
            net.clock = deadline + 5_000
            XCTAssertNotNil(a.session?.submitLive(.init(n: 1)), "claim + my move")
            let ub = try url(b), ua = try url(a)
            let toA = try XCTUnwrap(a.session?.integrate(ub)), toB = try XCTUnwrap(b.session?.integrate(ua))
            if lateFirst {
                XCTAssertEqual(toA, .adopted(at: 1, by: 1), "B was first")
                XCTAssertEqual(toB, .ignored)
                XCTAssertFalse(R.isTimeout(a.session!.record.moves[1].m))
            } else {
                XCTAssertEqual(toA, .ignored)
                XCTAssertEqual(toB, .adopted(at: 1, by: 0), "A's claim was first")
                XCTAssertTrue(R.isTimeout(b.session!.record.moves[1].m))
            }
            XCTAssertTrue(sameChain(a.session!.record, b.session!.record))
            // Re-opening the losing bubble later just shows the winning chain (no "Older move").
            let loser = lateFirst ? ua : ub
            let reopened = GameSession<R>.make(.open(loser), descriptor: liveCount, transport: a.transport, store: a.store)
            XCTAssertNil(reopened.problem)
            XCTAssertTrue(sameChain(reopened.record, a.session!.record))
        }
    }

    func testForgedMoveForMySeatIsRejectedButTimeoutsAreAllowed() throws {
        let (net, _) = try handMatch(3)
        let a = net.devices[0], victim = net.devices[1], evil = net.devices[2]
        XCTAssertNotNil(a.session?.submitLive(.init(n: 2)))
        let u = try url(a)
        victim.receive(u); evil.receive(u)
        // Evil plays seat 1 (the victim's turn) with a normal move and signs it (same app key).
        var forged = evil.session!.record
        forged.moves.append(SeatedMove(seat: 1, move: .init(n: 3)))
        forged.times.append(LiveChain<R>.lastTime(forged) + 1_000)
        let fstate = try MatchEngine.replay(forged, live: liveCount.live).last!
        let furl = try MatchCodec.encode(forged, finalState: fstate, senderID: evil.id)
        let before = victim.session!.record
        XCTAssertEqual(victim.session?.integrate(furl), .rejected(.forgedSeat))
        XCTAssertEqual(victim.session?.record, before, "nothing changed")
        let opened = GameSession<R>.make(.open(furl), descriptor: liveCount, transport: victim.transport, store: victim.store)
        XCTAssertEqual(opened.problem, .error(.forgedSeat))
        // A timeout for my seat, claimed after my deadline, is fine.
        net.clock = LiveChain<R>.lastTime(before) + T + 10
        XCTAssertNotNil(evil.session?.submitLive(.init(n: 1)))
        XCTAssertEqual(victim.session?.integrate(try url(evil)), .extended(from: 1))
        // ...but a timeout claimed too early doesn't even replay.
        var early = before
        early.moves.append(SeatedMove(seat: 1, move: .init(n: 0, cl: 2)))
        early.times.append(LiveChain<R>.lastTime(before) + T - 1)
        XCTAssertThrowsError(try MatchEngine.replay(early, live: liveCount.live))
    }

    // MARK: Units: timeouts, fork choice, decode, lobby order

    private func record(players: Int, moves: [(Seat, R.Move, Int)], start: Int = epoch) -> MatchRecord<R> {
        MatchRecord<R>(gameID: liveCount.id, rulesVersion: liveCount.rulesVersion, matchID: "m1", seed: MatchSeed(42),
                       players: (0..<players).map { "p\($0)" }, options: [:], moves: moves.map { SeatedMove(seat: $0.0, move: $0.1) },
                       profiles: [], times: moves.map(\.2), startTime: start)
    }

    func testTimeoutValidation() throws {
        let live = liveCount.live
        XCTAssertNoThrow(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 0, cl: 1), epoch + T)]), live: live))
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 0, cl: 1), epoch + T - 1)]), live: live), "too early")
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 0, cl: 0), epoch + T)]), live: live), "self claim")
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 0, cl: 5), epoch + T)]), live: live), "no such seat")
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 2), epoch - 1)]), live: live), "before the start")
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 3, moves: [(0, .init(n: 2), epoch + 9), (1, .init(n: 2), epoch + 5)]), live: live),
                             "times go backwards")
        // A normal move has no deadline (a late play is valid if nobody claimed first).
        XCTAssertNoThrow(try MatchEngine.replay(record(players: 2, moves: [(0, .init(n: 2), epoch + 10 * T)]), live: live))
        // Timeouts after a normal move count from that move.
        XCTAssertThrowsError(try MatchEngine.replay(record(players: 2, moves: [(0, .init(n: 2), epoch + 100),
                                                                              (1, .init(n: 0, cl: 0), epoch + 100 + T - 1)]), live: live))
    }

    func testForkChoice() {
        let base = record(players: 2, moves: [(0, .init(n: 1), epoch + 100)])
        var early = base, late = base
        early.moves.append(SeatedMove(seat: 1, move: .init(n: 1))); early.times.append(epoch + 200)
        late.moves.append(SeatedMove(seat: 1, move: .init(n: 3))); late.times.append(epoch + 300)
        XCTAssertEqual(LiveChain<R>.relation(mine: late, theirs: early), .diverge(index: 1, theirsWins: true))
        XCTAssertEqual(LiveChain<R>.relation(mine: early, theirs: late), .diverge(index: 1, theirsWins: false))
        XCTAssertEqual(LiveChain<R>.relation(mine: base, theirs: early), .theirsExtends(from: 1))
        XCTAssertEqual(LiveChain<R>.relation(mine: early, theirs: base), .mineCovers)
        XCTAssertEqual(LiveChain<R>.relation(mine: early, theirs: early), .mineCovers)
        // A shorter winning fork beats a longer losing one.
        var longer = late
        longer.moves.append(SeatedMove(seat: 0, move: .init(n: 2))); longer.times.append(epoch + 400)
        XCTAssertEqual(LiveChain<R>.relation(mine: longer, theirs: early), .diverge(index: 1, theirsWins: true))
        // Equal timestamps: the smaller entry hash wins, the same on both sides.
        var tieA = base, tieB = base
        tieA.moves.append(SeatedMove(seat: 1, move: .init(n: 2))); tieA.times.append(epoch + 250)
        tieB.moves.append(SeatedMove(seat: 1, move: .init(n: 3))); tieB.times.append(epoch + 250)
        let aWins = LiveChain<R>.entryHash(tieA, 1) < LiveChain<R>.entryHash(tieB, 1)
        XCTAssertEqual(LiveChain<R>.relation(mine: tieB, theirs: tieA), .diverge(index: 1, theirsWins: aWins))
        XCTAssertEqual(LiveChain<R>.relation(mine: tieA, theirs: tieB), .diverge(index: 1, theirsWins: !aWins))
        // A different start / seed / players = another match.
        var other = early
        other.startTime = epoch + 1
        XCTAssertEqual(LiveChain<R>.relation(mine: early, theirs: other), .incompatible)
    }

    private func wire(_ edit: (inout [String: Any]) -> Void) throws -> URL {
        let r = record(players: 3, moves: [(0, .init(n: 2), epoch + 100)])
        let st = try MatchEngine.replay(r, live: liveCount.live).last!
        let packet = try MatchPacket.open(try MatchCodec.encode(r, finalState: st, senderID: "p0"))
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: packet.json) as? [String: Any])
        edit(&obj)
        return MatchPacket.makeURL(gameID: liveCount.id, json: try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))
    }

    private func decodes(_ url: URL) -> Bool { (try? MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: liveCount)) != nil }

    func testDecodeWithVariableSeats() throws {
        for n in 2...8 {
            let r = record(players: n, moves: [(0, .init(n: 1), epoch + 5)])
            let st = try MatchEngine.replay(r, live: liveCount.live).last!
            let url = try MatchCodec.encode(r, finalState: st, senderID: "p0")
            let d = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: liveCount)
            XCTAssertEqual(d.record.players.count, n)
            XCTAssertEqual(d.record.times, [epoch + 5])
            XCTAssertEqual(d.record.startTime, epoch)
        }
        XCTAssertTrue(decodes(try wire { _ in }))
        XCTAssertFalse(decodes(try wire { $0["p"] = ["p0"] }), "1 seat < minSeats")
        XCTAssertFalse(decodes(try wire { $0["p"] = (0..<9).map { "p\($0)" } }), "9 seats > seats")
        XCTAssertFalse(decodes(try wire { $0["p"] = ["p0", "p0", "p2"] }), "duplicate players")
        XCTAssertFalse(decodes(try wire { $0["p"] = ["p0", "", "p2"] }), "empty seat")
        XCTAssertFalse(decodes(try wire { $0["st"] = nil }), "no start time")
        XCTAssertFalse(decodes(try wire { $0["t"] = nil }), "no times")
        XCTAssertFalse(decodes(try wire { $0["t"] = [-5] }), "negative delta")
        XCTAssertFalse(decodes(try wire { $0["t"] = [1, 2] }), "times/moves mismatch")
        // Classic games: seat count stays exact and their packets carry no live keys (wire unchanged).
        let fd = FourInARowGame.descriptor
        XCTAssertNil(fd.live)
        let fr = MatchRecord<FourInARowRules>(gameID: fd.id, rulesVersion: fd.rulesVersion, matchID: "c", seed: MatchSeed(1),
                                              players: ["a", "b"], options: [:], moves: [SeatedMove(seat: 0, move: .init(c: 3))])
        let fs = try MatchEngine.replay(fr).last!
        let fjson = try MatchPacket.open(try MatchCodec.encode(fr, finalState: fs, senderID: "a")).json
        let fobj = try XCTUnwrap(JSONSerialization.jsonObject(with: fjson) as? [String: Any])
        XCTAssertNil(fobj["t"]); XCTAssertNil(fobj["st"]); XCTAssertNil(fobj["l"])
        var three = fr
        three.players = ["a", "b", "c"]
        XCTAssertThrowsError(try MatchCodec.decode(try MatchPacket.open(try MatchCodec.encode(three, finalState: fs, senderID: "a")),
                                                   as: FourInARowRules.self, descriptor: fd))
    }

    func testLobbyUnionOrderAndPackets() throws {
        let host = LiveLobby.Member(id: "zed", profile: PlayerProfile(avatar: nil, name: "Zed").wire, joinedAt: epoch + 900)
        let base = LiveLobby(gameID: liveCount.id, rulesVersion: liveCount.rulesVersion, matchID: "L1", seed: MatchSeed(7),
                             host: host, created: epoch)
        let joins = [LiveLobby.Member(id: "b", profile: "", joinedAt: epoch + 50),
                     LiveLobby.Member(id: "a", profile: "", joinedAt: epoch + 50),
                     LiveLobby.Member(id: "c", profile: "", joinedAt: epoch + 10),
                     LiveLobby.Member(id: "d", profile: "", joinedAt: epoch + 400)]
        var rng = SeededRandom(seed: MatchSeed(11), stream: 2)
        var results: [[String]] = []
        for _ in 0..<12 {
            // Each device saw a random subset first, then everything (G-Set union, any order).
            var order = joins
            for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            var l = base
            for m in order {
                var single = base
                single.join(m)
                l.merge(single)
            }
            l.join(joins[0])   // duplicates are harmless
            results.append(l.members.map(\.id))
        }
        for r in results { XCTAssertEqual(r, ["zed", "c", "a", "b", "d"], "host first, then (join time, id)") }
        // A re-join keeps the earliest time; another host's lobby never merges.
        var l = base
        l.join(.init(id: "a", profile: "", joinedAt: epoch + 70))
        l.join(.init(id: "a", profile: "", joinedAt: epoch + 60))
        XCTAssertEqual(l.members.last?.joinedAt, epoch + 60)
        var foreign = LiveLobby(gameID: liveCount.id, rulesVersion: 1, matchID: "L1", seed: MatchSeed(7),
                                host: .init(id: "x", profile: "", joinedAt: epoch), created: epoch)
        foreign.join(.init(id: "y", profile: "", joinedAt: epoch))
        XCTAssertFalse(l.merge(foreign))
        // Round trip through the signed packet + store union; cancelling is sticky.
        let url = try l.url(senderID: "zed")
        XCTAssertEqual(LiveLobby.kind(of: url), .lobby(matchID: "L1"))
        let back = try LiveLobby.decode(url, descriptor: liveCount)
        XCTAssertEqual(back.members, l.members)
        XCTAssertThrowsError(try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: liveCount), "a lobby isn't a match")
        let st = MatchStore(defaults: suite, prefix: "lobby.t.")
        st.reset()
        st.mergeLiveLobby(back)
        var cancelled = back
        cancelled.cancelled = true
        XCTAssertTrue(st.mergeLiveLobby(cancelled).cancelled)
        XCTAssertTrue(st.mergeLiveLobby(back).cancelled, "cancel is sticky")
    }

    func testLiveCountPassesTheContractSelfTest() {
        var config = SelfTestConfig()
        config.matches = 28
        let report = SelfTest.run(R.self, descriptor: liveCount, config: config)
        XCTAssertTrue(report.passed, report.description)
        XCTAssertEqual(report.matchesPlayed, 28)
    }

    func testOutgoingTurnNamesTheNextPlayer() throws {
        let (net, _) = try handMatch(3)
        let s = try XCTUnwrap(net.devices[0].session)
        XCTAssertNotNil(s.submitLive(.init(n: 1)))
        let turn = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        XCTAssertEqual(turn.activePlayerID, "dev1")
        XCTAssertFalse(turn.isLobby)
        let lobby = try XCTUnwrap(net.devices[0].store.liveLobby(match: s.record.matchID))
        let lt = try XCTUnwrap(LiveLobbyFlow.turn(lobby, descriptor: liveCount, transport: net.devices[0].transport, iconDrawer: { _, _ in }))
        XCTAssertTrue(lt.isLobby)
        XCTAssertEqual(lt.bubble.subcaption, "dev0 is starting a game · Tap to join")
    }
}
