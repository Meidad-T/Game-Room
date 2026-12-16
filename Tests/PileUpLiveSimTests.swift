import XCTest
@testable import GameRoomLab

// FULL Pile Up matches over the REAL live core (docs/specs/LIVE_PLAY.md, docs/specs/PILE_UP.md): N virtual devices with
// their own MatchStores, transports and skewed clocks, a lossy reordering network, "catch-up" bubble taps, PileUpBot
// players that sometimes idle (timeouts, kicks), late plays racing claims, forged packets aimed at a seat.

// MARK: - Pile Up with rigged deals (same engine, bot and core; only the deal differs)

/// The real Pile Up rules with a rigged first deal, to force long draw chains or Dumps in full live matches.
protocol PileUpDealtRules: GameRules where State == PileUpState, Move == PileUpAction {
    /// 7 cards per seat + the rest of the deck (END = top).
    static func deal(seed: MatchSeed, seats: Int) -> (hands: [[Int]], rest: [Int])
}

extension PileUpDealtRules {
    static func newMatch(_ setup: MatchSetup) -> PileUpState {
        let n = min(max(setup.seats, PileUpEngine.minSeats), PileUpEngine.maxSeats)
        let d = deal(seed: setup.seed, seats: n)
        var top: [Int] = []   // newGame deals one card at a time, seat 0 first, from the END of the deck
        for r in 0..<PileUpCards.handSize { for s in 0..<n { top.append(d.hands[s][r]) } }
        return PileUpEngine.newGame(deck: d.rest + top.reversed(), seed: setup.seed, seats: n)
    }
    static func validate(_ m: PileUpAction, by seat: Seat, in s: PileUpState) -> MoveCheck { PileUpRules.validate(m, by: seat, in: s) }
    static func apply(_ m: PileUpAction, by seat: Seat, to s: PileUpState) -> PileUpState { PileUpRules.apply(m, by: seat, to: s) }
    static func phase(of s: PileUpState) -> MatchPhase { PileUpRules.phase(of: s) }
    static func scoreboard(of s: PileUpState) -> Scoreboard { PileUpRules.scoreboard(of: s) }
    static func botMove(for seat: Seat, in s: PileUpState, rng: inout SeededRandom) -> PileUpAction {
        PileUpRules.botMove(for: seat, in: s, rng: &rng)
    }
    static func timeoutMove(for seat: Seat, claimedBy: Seat) -> PileUpAction? { PileUpRules.timeoutMove(for: seat, claimedBy: claimedBy) }
    static func isTimeout(_ m: PileUpAction) -> Bool { PileUpRules.isTimeout(m) }
    static func wireCompacted(_ m: PileUpAction) -> PileUpAction { PileUpRules.wireCompacted(m) }
    static func fingerprint(of s: PileUpState) -> String { PileUpRules.fingerprint(of: s) }
}

/// A shuffled deck to take cards from.
struct PileUpPool {
    var ids: [Int]
    init(seed: MatchSeed, stream: UInt64) {
        var rng = SeededRandom(seed: seed, stream: stream)
        ids = Array(0..<PileUpCards.count)
        rng.shuffle(&ids)
    }
    mutating func take(_ n: Int, where ok: (PileUpCard) -> Bool) -> [Int] {
        var out: [Int] = []
        while out.count < n, let i = ids.firstIndex(where: { ok(PileUpCards.all[$0]) }) { out.append(ids.remove(at: i)) }
        return out
    }
}

/// Every seat is dealt several draw cards (+2/+4/+6/+8): stacks go around the table.
enum PileUpStackDealRules: PileUpDealtRules {
    static func deal(seed: MatchSeed, seats n: Int) -> (hands: [[Int]], rest: [Int]) {
        var pool = PileUpPool(seed: seed, stream: 0x57AC)
        let per = max(2, min(4, 20 / n))
        let hands = (0..<n).map { _ -> [Int] in
            let d = pool.take(per) { $0.isDrawCard }
            return d + pool.take(PileUpCards.handSize - d.count) { !$0.isDrawCard }
        }
        return (hands, pool.ids)
    }
}

/// Every seat (up to the 7 Dumps) gets a Dump and a run of one color (its Reverse and Skip first, so they are often
/// dumped before the last card); a run of 6 = a whole hand dumped (win mid-Dump).
enum PileUpDumpDealRules: PileUpDealtRules {
    static func deal(seed: MatchSeed, seats n: Int) -> (hands: [[Int]], rest: [Int]) {
        var pool = PileUpPool(seed: seed, stream: 0xD0AA)
        var rng = SeededRandom(seed: seed, stream: 0xD0AB)
        let hands = (0..<n).map { _ -> [Int] in
            let dump = pool.take(1) { $0.kind == .dump }
            let color = Int(rng.next() % 4), run = [2, 3, 4, 6][Int(rng.next() % 4)]
            var same = pool.take(run >= 3 ? 1 : 0) { $0.kind == .reverse && $0.color == color }
            same += pool.take(run >= 3 ? 1 : 0) { $0.kind == .skip && $0.color == color }
            same += pool.take(min(run, PileUpCards.handSize - dump.count) - same.count) { !$0.isWild && $0.color == color }
            return dump + same + pool.take(PileUpCards.handSize - dump.count - same.count) { $0.kind != .dump }
        }
        return (hands, pool.ids)
    }
}

private func hiddenLive(_ id: String) -> GameDescriptor {
    GameDescriptor(id: id, name: "Pile Up (sim)", tagline: "", category: .new, seats: 8, accent: PileUpGame.accent,
                   isHidden: true, live: PileUpGame.descriptor.live)
}
private let stackDeal = hiddenLive("pile-up-stacks")
private let dumpDeal = hiddenLive("pile-up-dumps")
private let puT = 25_000
private var puSimCounter = 0

// MARK: - Statistics

struct PUSimStats {
    var matches = 0, moves = 0, maxMoves = 0, forks = 0, claims = 0, timeouts = 0, kicks = 0, maxStack = 0
    var dumps = 0, dumpDone = 0, dumpAuto = 0, midDumpWins = 0, lastStanding = 0, capped = 0
    var forgeries = 0, catchUps = 0, probes = 0, recoveries = 0, midDumpTimeouts = 0, aroundTable = 0
    var maxURL: [Int: Int] = [:]

    mutating func add(_ o: PUSimStats) {
        matches += o.matches; moves += o.moves; maxMoves = max(maxMoves, o.maxMoves); forks += o.forks
        claims += o.claims; timeouts += o.timeouts; kicks += o.kicks; maxStack = max(maxStack, o.maxStack)
        dumps += o.dumps; dumpDone += o.dumpDone; dumpAuto += o.dumpAuto; midDumpWins += o.midDumpWins
        lastStanding += o.lastStanding; capped += o.capped; forgeries += o.forgeries; catchUps += o.catchUps
        probes += o.probes; recoveries += o.recoveries; midDumpTimeouts += o.midDumpTimeouts; aroundTable += o.aroundTable
        for (k, v) in o.maxURL { maxURL[k] = max(maxURL[k] ?? 0, v) }
    }

    var line: String {
        let urls = maxURL.keys.sorted().map { "\($0)p \(maxURL[$0]!)" }.joined(separator: ", ")
        return "matches \(matches), moves avg \(matches > 0 ? moves / matches : 0) max \(maxMoves), forks adopted \(forks), "
            + "claims \(claims) (timeouts \(timeouts), mid-Dump \(midDumpTimeouts)), kicks \(kicks), strike resets \(recoveries), max stack \(maxStack) (stacks longer than the table \(aroundTable)), "
            + "dumps \(dumps) (Done \(dumpDone), auto-end \(dumpAuto), mid-Dump wins \(midDumpWins)), "
            + "last-standing wins \(lastStanding), capped \(capped), forgeries rejected \(forgeries), catch-ups \(catchUps), "
            + "spectator/removed probes \(probes), max packet chars [\(urls)]"
    }
}

// MARK: - Virtual devices + a lossy, reordering network

final class PUClock { var ms = 1_800_000_000_000 }

struct PUGen: RandomNumberGenerator {
    var r: SeededRandom
    mutating func next() -> UInt64 { r.next() }
}

@MainActor final class PUSimTransport: MatchTransport {
    let id: String, profile: String, skewMs: Int, clock: PUClock
    init(id: String, profile: String, skewMs: Int, clock: PUClock) {
        self.id = id; self.profile = profile; self.skewMs = skewMs; self.clock = clock
    }
    var localPlayerID: String { id }
    var conversationKey: String { "pu-sim" }
    var countsRecords: Bool { false }
    var sendTitle: String { "Send" }
    var localProfileCode: String { profile }
    var now: Date { Date(timeIntervalSince1970: Double(clock.ms + skewMs) / 1000) }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { playerID }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}

@MainActor final class PUSimDevice<R: GameRules> where R.State == PileUpState, R.Move == PileUpAction {
    enum Policy: Equatable {
        case normal
        /// Never acts (timed out, kicked after 3).
        case idle
        /// Sits out this percentage of its turns (timed out, strikes reset by its next move).
        case flaky(UInt64)
        /// Always plays a little after its deadline (races the claims).
        case late
    }
    let index: Int
    let transport: PUSimTransport
    let store: MatchStore
    var policy = Policy.normal
    var session: GameSession<R>?
    var actAt: Int?
    var planKey = ""
    /// Live packets this device misses (nil = the network's rate).
    var dropRate: UInt64?
    /// How often the user taps the newest bubble (ms).
    var catchUp: ClosedRange<Int> = 8_000...30_000
    var nextCatchUp = Int.max
    /// Entries this device made itself ("index|time|seat|move").
    var made = Set<String>()
    /// Bubble taps that brought this device further than it was.
    var caughtUp = 0
    var id: String { transport.id }
    var nowMs: Int { transport.clock.ms + transport.skewMs }

    init(index: Int, transport: PUSimTransport, store: MatchStore) {
        self.index = index; self.transport = transport; self.store = store
    }
}

@MainActor final class PUSimNet<R: GameRules> where R.State == PileUpState, R.Move == PileUpAction {
    typealias Device = PUSimDevice<R>
    let descriptor: GameDescriptor
    let clock = PUClock()
    var rng: SeededRandom
    var devices: [Device] = []
    var queue: [(at: Int, to: Int, url: URL)] = []
    var transcript: [URL] = []
    var lobbyTranscript: [URL] = []
    private var decoded: [URL: MatchRecord<R>] = [:]
    var lastProgress = 0
    var dropRate: UInt64 = 0
    var delay: ClosedRange<Int> = 30...2_500
    /// Percent of Dump steps where an odd-numbered device taps Done early (or right away = a plain color change);
    /// even-numbered devices dump everything they can (auto-end, wins mid-Dump).
    var doneRate: UInt64 = 0
    /// Every this many ms a forged packet (a move for the seat to act, made by another device) is shown to its victim.
    var forgeEvery: Int?
    var nextForge = 0
    var players: [String] = []
    var stats = PUSimStats()
    var problems: [String] = []

    init(_ descriptor: GameDescriptor, seed: UInt64, devices n: Int, skew: Bool = true, suite: UserDefaults) {
        puSimCounter += 1
        self.descriptor = descriptor
        rng = SeededRandom(seed: MatchSeed(seed), stream: 0x9E)
        var gen = PUGen(r: SeededRandom(seed: MatchSeed(seed), stream: 0xA7))
        for i in 0..<n {
            // Realistic sizes: 36-char ids, avatar + name profiles.
            let id = String(format: "%08X-4B1C-4E2A-9D3F-%012X", i + 1, Int(seed % 100_000) * 16 + i)
            let profile = PlayerProfile(avatar: AvatarParts.random(using: &gen), name: "Player \(i + 1)").wire
            let store = MatchStore(defaults: suite, prefix: "pusim.\(puSimCounter).\(i).")
            store.reset()
            let t = PUSimTransport(id: id, profile: profile, skewMs: skew ? range(-2_000...2_000) : 0, clock: clock)
            devices.append(Device(index: i, transport: t, store: store))
        }
    }

    func roll(_ n: UInt64) -> UInt64 { rng.next() % n }
    func range(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(rng.next() % UInt64(r.upperBound - r.lowerBound + 1)) }
    func problem(_ text: String) { if problems.count < 40 { problems.append(text) } }
    func device(_ id: String) -> Device? { devices.first { $0.id == id } }

    // MARK: Network

    func broadcast(from: Int, _ url: URL, match: Bool) {
        if match {
            transcript.append(url)
            let n = url.absoluteString.count, seats = players.count
            stats.maxURL[seats] = max(stats.maxURL[seats] ?? 0, n)
            if n >= 5_000 { problem("a \(seats)-seat packet has \(n) chars") }
        } else {
            lobbyTranscript.append(url)
        }
        for d in devices where d.index != from {
            if roll(100) < (d.dropRate ?? dropRate) { continue }   // not live-received (still in the chat history)
            queue.append((clock.ms + range(delay), d.index, url))
        }
    }

    func send(_ d: Device) {
        guard let s = d.session, let url = try? MatchCodec.encode(s.record, finalState: s.current, senderID: d.id) else {
            problem("device \(d.index) couldn't encode"); return
        }
        s.markDelivered()
        broadcast(from: d.index, url, match: true)
    }

    /// Delivers what's due (random delays = reordering), lets devices tap the newest bubble now and then, act, then
    /// advances 100 ms.
    func tick() {
        let now = clock.ms
        if queue.contains(where: { $0.at <= now }) {
            let due = queue.filter { $0.at <= now }
            queue.removeAll { $0.at <= now }
            for item in due { receive(devices[item.to], item.url) }
        }
        for d in devices {
            if now >= d.nextCatchUp {
                d.nextCatchUp = now + range(d.catchUp)
                if let last = transcript.last { stats.catchUps += 1; open(d, last) }
            }
            step(d)
        }
        if let every = forgeEvery, now >= nextForge {
            nextForge = now + every
            forge()
        }
        clock.ms += 100
    }

    func flush() { while !queue.isEmpty { tick() } }

    /// false if nobody could act for 15 minutes (a hung match).
    @discardableResult
    func run(maxMs: Int, until done: () -> Bool) -> Bool {
        let end = clock.ms + maxMs
        while clock.ms < end, !done() {
            tick()
            if clock.ms - lastProgress > 900_000 { problem("stalled after \(devices[0].session?.moveCount ?? -1) moves"); return false }
        }
        return true
    }

    var seatedDone: Bool {
        devices.allSatisfy { !players.contains($0.id) || $0.session?.phase.isFinished == true }
    }

    /// Plays on until every seated device is done; then everyone scrolls the chat history (opens the best chain plus
    /// a random handful of older bubbles, in a random order) and play resumes if that chain wasn't finished.
    func playOut() {
        for _ in 0..<8 {
            let alive = run(maxMs: 1_800_000) { queue.isEmpty && seatedDone }
            sweep()
            if !alive { break }
            if seatedDone { break }
        }
    }

    func sweep() {
        flush()
        guard let best = bestChainURL() else { return }
        for d in devices {
            var order = [best] + (0..<min(8, transcript.count)).map { _ in transcript[Int(roll(UInt64(transcript.count)))] }
            for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, Int(roll(UInt64(i + 1)))) }
            for url in order { open(d, url) }
        }
    }

    /// The fork-choice maximum of everything ever sent (what every device must end on).
    func bestChainURL() -> URL? {
        var best: (URL, MatchRecord<R>)?
        for url in Set(transcript) {
            guard let r = decoded[url] ?? (try? MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor).record) else {
                problem("an honest packet doesn't decode"); continue
            }
            decoded[url] = r
            guard let b = best else { best = (url, r); continue }
            switch LiveChain<R>.relation(mine: b.1, theirs: r) {
            case .theirsExtends, .diverge(_, theirsWins: true): best = (url, r)
            case .incompatible: problem("two matches in one transcript")
            default: break
            }
        }
        return best?.0
    }

    // MARK: Device behaviour

    func receive(_ d: Device, _ url: URL) {
        switch LiveLobby.kind(of: url) {
        case .lobby?:
            _ = LiveLobbyFlow.receive(url, descriptor: descriptor, store: d.store)
        case .match?:
            guard let s = d.session else { open(d, url); return }
            switch s.integrate(url) {
            case .extended(let from): audit(d, from: from)
            case .adopted(let at, _): stats.forks += 1; audit(d, from: at)
            case .rejected(let e): problem("device \(d.index) rejected an honest packet: \(e)")
            case .ignored: break
            }
        case nil:
            problem("unknown packet")
        }
    }

    /// Opening a bubble (tapping it in the transcript) = a fresh session integrated against the stored chain.
    func open(_ d: Device, _ url: URL) {
        guard case .match? = LiveLobby.kind(of: url) else { receive(d, url); return }
        let s = GameSession<R>.make(.open(url), descriptor: descriptor, transport: d.transport, store: d.store)
        if let p = s.problem { problem("device \(d.index) couldn't open an honest bubble: \(p)"); return }
        if s.moveCount > (d.session?.moveCount ?? 0) { d.caughtUp += 1 }
        d.session = s
        audit(d, from: 0)
    }

    static func key(_ r: MatchRecord<R>, _ i: Int) -> String {
        let e = r.moves[i]
        return "\(i)|\(r.times[i])|\(e.s)|\(e.m.k),\(e.m.c),\(e.m.col),\(e.m.cl)"
    }

    /// Every state this device accepted conserves the 123 cards (and the engine's other invariants), and every
    /// non-timeout entry for its own seat is one it made itself.
    func audit(_ d: Device, from: Int) {
        guard let s = d.session else { return }
        for i in max(0, from)..<s.states.count {
            if let v = PileUpEngine.invariantViolation(s.states[i]) { problem("device \(d.index) accepted a bad state \(i): \(v)"); break }
            stats.maxStack = max(stats.maxStack, s.states[i].stack)
        }
        guard let me = s.record.players.firstIndex(of: d.id) else { return }
        for i in max(0, from)..<s.record.moves.count where s.record.moves[i].s == me && !R.isTimeout(s.record.moves[i].m) {
            if !d.made.contains(Self.key(s.record, i)) { problem("device \(d.index) accepted a move for its seat it never made (\(i))") }
        }
    }

    /// Acts when due: its own turn (after a think time), or a claim once it's due (after a short reaction time).
    func step(_ d: Device) {
        guard let s = d.session, s.problem == nil else { return }
        guard let seat = s.record.players.firstIndex(of: d.id) else {
            if roll(40) == 0 { probe(d, s, "spectator") }
            return
        }
        if s.current.removed[seat] {
            if roll(40) == 0 { probe(d, s, "removed") }
            return
        }
        guard !s.phase.isFinished, d.policy != .idle else { return }
        let key = "\(s.moveCount)|\(LiveChain<R>.lastTime(s.record))"
        if key != d.planKey { d.planKey = key; d.actAt = nil }
        let mine = s.isLocalTurn
        var claim: LiveChain<R>.Claim?
        if !mine {
            guard d.nowMs >= LiveChain<R>.lastTime(s.record) + puT else { return }
            claim = s.canClaim()
            guard claim != nil else { return }
        }
        if d.actAt == nil {
            if mine, case .flaky(let pct) = d.policy, roll(100) < pct {
                d.actAt = Int.max                       // sits this one out
            } else if mine, d.policy == .late, let t = s.liveTurn() {
                d.actAt = GameSession<R>.epochMs(t.deadline) - d.transport.skewMs + range(300...6_000)
            } else if mine {
                d.actAt = clock.ms + (roll(12) == 0 ? range(22_000...29_000) : range(300...5_000))
            } else {
                d.actAt = clock.ms + range(0...3_500)
            }
        }
        guard let at = d.actAt, clock.ms >= at else { return }
        d.actAt = nil
        let sub: GameSession<R>.LiveSubmit?
        if let c = claim, c.endsMatch {
            sub = s.submitClaim()
        } else {
            guard var m = s.liveBotMove() else { problem("device \(d.index): no bot move"); return }
            let base = claim?.finalState ?? s.current
            if base.dump != nil, doneRate > 0, d.index % 2 == 1, roll(100) < doneRate { m = .dumpDone }
            sub = s.submitLive(m)
        }
        guard let sub, let first = sub.steps.first else { problem("device \(d.index) couldn't submit"); return }
        if !sub.skipped.isEmpty { stats.claims += 1 }
        lastProgress = clock.ms
        for st in sub.steps { d.made.insert(Self.key(s.record, st.index)) }
        audit(d, from: first.index)
        send(d)
    }

    /// Spectators and removed seats can never act.
    func probe(_ d: Device, _ s: GameSession<R>, _ who: String) {
        stats.probes += 1
        let n = s.record.moves.count
        if s.isLocalTurn || s.canClaim() != nil || s.liveBotMove() != nil || s.submitLive(.draw) != nil
            || s.submitClaim() != nil || s.record.moves.count != n {
            problem("a \(who) device (\(d.index)) could act")
        }
    }

    /// A forged packet: device E appends a legal move for the seat to act (someone else) and shows it ONLY to that
    /// seat's device (third parties can't tell it from an honest move). The victim must never accept it, live or opened.
    func forge() {
        let cands = devices.filter { $0.session?.problem == nil && $0.session?.localSeat != nil && $0.session?.phase.isFinished == false }
        guard !cands.isEmpty else { return }
        let e = cands[Int(roll(UInt64(cands.count)))]
        let s = e.session!
        guard case .turn(let v) = s.phase, v != s.localSeat, let victim = device(s.record.players[v]),
              let vs = victim.session, vs.problem == nil else { return }
        var r = SeededRandom(seed: MatchSeed(rng.next()), stream: 1)
        let m = R.botMove(for: v, in: s.current, rng: &r)
        guard R.validate(m, by: v, in: s.current) == .ok else { return }
        var forged = s.record
        forged.moves.append(SeatedMove(seat: v, move: m))
        forged.times.append(max(LiveChain<R>.lastTime(forged) + 700, e.nowMs))
        guard let url = try? MatchCodec.encode(forged, finalState: R.apply(m, by: v, to: s.current), senderID: e.id) else { return }
        stats.forgeries += 1
        let before = vs.record
        switch vs.integrate(url) {
        case .extended, .adopted: problem("device \(victim.index) accepted a forged move for its seat")
        default: break
        }
        if vs.record != before { problem("a forged packet changed device \(victim.index)") }
        let opened = GameSession<R>.make(.open(url), descriptor: descriptor, transport: victim.transport, store: victim.store)
        if opened.problem == nil && opened.record != before { problem("opening a forged bubble changed device \(victim.index)") }
    }

    // MARK: Lobby

    /// Host creates; `joiners` join at once (before seeing each other), or `racing`: at random times while the host
    /// starts at ~2.5 s with whoever it has seen; `late` more devices join after the start. Returns the started record.
    func lobbyAndStart(joiners: Int, late: Int, racing: Bool) -> MatchRecord<R>? {
        let host = devices[0]
        let lobby = LiveLobbyFlow.create(descriptor, transport: host.transport, store: host.store, seed: MatchSeed(rng.next()))
        guard let u = try? lobby.url(senderID: host.id) else { return nil }
        broadcast(from: 0, u, match: false)
        func join(_ d: Device) {
            let base = d.store.liveLobby(match: lobby.matchID) ?? lobby   // from the bubble if not received live
            let joined = LiveLobbyFlow.join(base, transport: d.transport, store: d.store)
            if let url = try? joined.url(senderID: d.id) { broadcast(from: d.index, url, match: false) }
        }
        let group = devices[1...joiners]
        if racing {
            var at: [Int: Int] = [:]
            for d in group { at[d.index] = clock.ms + range(200...4_500) }
            let startAt = clock.ms + 2_500
            while clock.ms < startAt || (host.store.liveLobby(match: lobby.matchID)?.members.count ?? 0) < 2 {
                for d in group where at[d.index].map({ $0 <= clock.ms }) == true { at[d.index] = nil; join(d) }
                tick()
            }
            for d in group where at[d.index] != nil { join(d) }   // they tap Join after the start
        } else {
            flush()
            for d in group { join(d) }   // simultaneous: nobody has seen the others yet
            flush()
            // Everyone taps the lobby bubbles they missed (random order): the union converges.
            for d in devices {
                var order = lobbyTranscript
                for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, Int(roll(UInt64(i + 1)))) }
                for u in order { receive(d, u) }
            }
        }
        guard let union = host.store.liveLobby(match: lobby.matchID) else { return nil }
        if !racing {
            for d in devices where d.store.liveLobby(match: lobby.matchID)?.members != union.members { problem("lobby union didn't converge on \(d.index)") }
        }
        guard let start = GameSession<R>.startLive(union, descriptor: descriptor, transport: host.transport, store: host.store) else { return nil }
        if GameSession<R>.startLive(union, descriptor: descriptor, transport: host.transport, store: host.store) != nil { problem("started twice") }
        host.session = start
        players = start.record.players
        lastProgress = clock.ms
        audit(host, from: 0)
        send(host)
        for d in devices[(joiners + 1)..<(joiners + 1 + late)] { join(d) }
        for d in devices { d.nextCatchUp = clock.ms + range(d.catchUp) }
        return start.record
    }
}

// MARK: - Tests

@MainActor final class PileUpLiveSimTests: XCTestCase {
    private let suite = UserDefaults(suiteName: "gr-tests-pileup-livesim")!
    private static var totals = PUSimStats()

    private struct Outcome<R: GameRules> where R.State == PileUpState, R.Move == PileUpAction {
        var net: PUSimNet<R>
        var record: MatchRecord<R>
        var states: [PileUpState]
        var final: PileUpState { states[states.count - 1] }
    }

    /// One full match: lobby, start, play to the end over the lossy network, then every check.
    @discardableResult
    private func simulate<R: GameRules>(_ rules: R.Type, _ descriptor: GameDescriptor, players: Int, seed: UInt64,
                                        late: Int = 0, racing: Bool = false, drop: UInt64 = 15,
                                        setup: (PUSimNet<R>) -> Void = { _ in },
                                        file: StaticString = #filePath, line: UInt = #line) throws -> Outcome<R>
    where R.State == PileUpState, R.Move == PileUpAction {
        let net = PUSimNet<R>(descriptor, seed: seed, devices: players + late, suite: suite)
        net.dropRate = drop
        setup(net)
        let tag = "\(descriptor.id), \(players) players, seed \(seed)"
        let started = try XCTUnwrap(net.lobbyAndStart(joiners: players - 1, late: late, racing: racing), tag, file: file, line: line)
        XCTAssertEqual(started.players.first, net.devices[0].id, "host first (\(tag))", file: file, line: line)
        if !racing {
            XCTAssertEqual(Set(started.players), Set(net.devices.prefix(players).map(\.id)), "everyone who joined plays (\(tag))", file: file, line: line)
        }
        let t0 = net.clock.ms
        net.playOut()
        let elapsed = net.clock.ms - t0

        // Every device (spectators included) ends on the same chain and the same final state.
        let chains = try net.devices.map { d -> (MatchRecord<R>, [PileUpState]) in
            let url = try XCTUnwrap(d.store.liveChainURL(match: started.matchID), "device \(d.index) has the chain (\(tag))", file: file, line: line)
            let dec = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor)
            return (dec.record, dec.states)
        }
        let (record, states) = chains[0]
        for (i, c) in chains.enumerated() {
            XCTAssertTrue(c.0.players == record.players && c.0.moves == record.moves && c.0.times == record.times
                          && c.0.startTime == record.startTime, "device \(i) converged (\(tag))", file: file, line: line)
            XCTAssertEqual(c.1.last, states.last, "device \(i) has the same final state (\(tag))", file: file, line: line)
            XCTAssertEqual(net.devices[i].session?.current, states.last, "device \(i)'s open session shows it (\(tag))", file: file, line: line)
        }
        XCTAssertEqual(try MatchEngine.replay(record, live: descriptor.live), states, file: file, line: line)
        if let best = net.bestChainURL() {
            let b = try MatchCodec.decode(try MatchPacket.open(best), as: R.self, descriptor: descriptor).record
            XCTAssertEqual(b.moves, record.moves, "everyone is on the fork-choice maximum (\(tag))", file: file, line: line)
        }
        XCTAssertTrue(net.problems.isEmpty, "\(tag): " + net.problems.prefix(6).joined(separator: " | "), file: file, line: line)

        // Finished, within the caps, with a consistent winner.
        let final = states[states.count - 1]
        guard case .finished(.win(let w)) = R.phase(of: final) else {
            XCTFail("match didn't finish (\(tag), \(record.moves.count) moves)", file: file, line: line)
            return Outcome(net: net, record: record, states: states)
        }
        XCTAssertLessThanOrEqual(record.moves.count, PileUpEngine.maxActions + 40, tag, file: file, line: line)
        XCTAssertLessThan(elapsed, 4 * 3_600_000, "sim time (\(tag))", file: file, line: line)
        XCTAssertFalse(final.removed[w], "a removed seat can't win (\(tag))", file: file, line: line)
        let capped = final.actions >= PileUpEngine.maxActions
        XCTAssertTrue(final.hands[w].isEmpty || final.activeSeats == [w] || capped, "how did seat \(w) win? (\(tag))", file: file, line: line)
        for d in net.devices {
            XCTAssertEqual(d.session?.phase, .finished(.win(w)), "device \(d.index) agrees on the winner (\(tag))", file: file, line: line)
            if !record.players.contains(d.id) { XCTAssertNil(d.session?.localSeat, "device \(d.index) spectates (\(tag))", file: file, line: line) }
        }

        // Statistics from the final chain.
        var st = net.stats
        st.matches = 1; st.moves = record.moves.count; st.maxMoves = record.moves.count
        st.timeouts = record.moves.filter { R.isTimeout($0.m) }.count
        st.kicks = final.removed.filter { $0 }.count
        st.lastStanding = final.activeSeats == [w] && !final.hands[w].isEmpty ? 1 : 0
        st.capped = capped ? 1 : 0
        for (i, e) in record.moves.enumerated() {
            let before = states[i], after = states[i + 1]
            if after.log.contains(where: { $0.kind == .dumpStarted }) { st.dumps += 1 }
            if after.log.contains(where: { $0.kind == .dumpEnded }) {
                if e.m.kind == .dumpDone { st.dumpDone += 1 } else if e.m.kind == .play { st.dumpAuto += 1 }
            }
            if before.dump != nil, after.winner != nil, e.m.kind == .play { st.midDumpWins += 1 }
            if !R.isTimeout(e.m), before.strikes[e.s] > 0 { st.recoveries += 1 }
            if R.isTimeout(e.m), before.dump != nil { st.midDumpTimeouts += 1 }
            if after.stackCards > after.activeSeats.count, before.stackCards <= before.activeSeats.count { st.aroundTable += 1 }
        }
        Self.totals.add(st)
        for d in net.devices { d.store.reset() }
        return Outcome(net: net, record: record, states: states)
    }

    private func report(_ name: String, _ s: PUSimStats) {
        print("PILEUP-SIM \(name): \(s.line)")
        print("PILEUP-SIM totals so far: \(Self.totals.line)")
    }

    /// Runs `body` and returns the stats of its matches (also added to the totals).
    private func measured(_ body: () throws -> Void) rethrows -> PUSimStats {
        let before = Self.totals
        Self.totals = PUSimStats()
        defer { let d = Self.totals; Self.totals = before; Self.totals.add(d) }
        try body()
        return Self.totals
    }

    // MARK: Full matches

    /// 2, 3, 4, 6 and 8 players, several seeds: skewed clocks, 10-20 % drops, flaky players (timeouts, strike
    /// resets), slow thinkers racing claims, a late joiner (spectator), forged packets aimed at the seat to act.
    func testFullMatchesWith2To8Players() throws {
        let s = try measured {
            for (players, seeds) in [(2, 3), (3, 3), (4, 3), (6, 2), (8, 2)] {
                for k in 0..<seeds {
                    try simulate(PileUpRules.self, PileUpGame.descriptor, players: players, seed: UInt64(players * 1_000 + k),
                                 late: k == 0 ? 1 : 0, drop: [10, 15, 20][k % 3]) { net in
                        net.forgeEvery = 40_000
                        net.devices[1].policy = .flaky(15)
                        if players > 2 { net.devices[players - 1].policy = .flaky(8) }
                    }
                }
            }
        }
        report("2-8 players", s)
        XCTAssertEqual(s.matches, 13)
        XCTAssertGreaterThan(s.timeouts, 10)
        XCTAssertGreaterThan(s.forgeries, 10)
        XCTAssertGreaterThan(s.recoveries, 0, "a flaky player's strikes reset when it plays again")
    }

    /// Joins race the start: whoever the host hasn't seen at Start (or joins later) spectates and never acts.
    func testRacingLobbyJoinsMakeSpectators() throws {
        var spectators = 0
        let s = try measured {
            for seed in 0..<UInt64(3) {
                let o = try simulate(PileUpRules.self, PileUpGame.descriptor, players: 6, seed: 7_000 + seed, late: 1,
                                     racing: true, drop: 15)
                XCTAssertGreaterThanOrEqual(o.record.players.count, 2)
                XCTAssertEqual(o.record.players.first, o.net.devices[0].id, "host first")
                spectators += o.net.devices.filter { !o.record.players.contains($0.id) }.count
            }
        }
        report("racing lobby", s)
        XCTAssertGreaterThan(spectators, 3, "some joins arrive after the start")
        XCTAssertGreaterThan(s.probes, 10)
    }

    /// Hands full of draw cards: +2/+4/+6/+8 chains grow around the table, big stacks get taken (reshuffles).
    func testStacksGrowAroundTheTable() throws {
        let s = try measured {
            for (k, players) in [3, 5, 8].enumerated() {
                try simulate(PileUpStackDealRules.self, stackDeal, players: players, seed: UInt64(8_000 + k), drop: 15) { net in
                    net.devices[players - 1].policy = .flaky(10)
                }
            }
        }
        report("stacks", s)
        XCTAssertGreaterThanOrEqual(s.maxStack, 20)
        XCTAssertGreaterThan(s.aroundTable, 0, "a stack went all the way around the table")
    }

    /// Dumps everywhere: Done tapped early (or at once), auto-ends, the last card's effect, wins mid-Dump, and
    /// timeouts mid-Dump (2 seats included).
    func testDumpSequencesDoneAutoEndAndWinsMidDump() throws {
        let s = try measured {
            for (k, players) in [2, 2, 2, 3, 4, 6].enumerated() {
                try simulate(PileUpDumpDealRules.self, dumpDeal, players: players, seed: UInt64(9_000 + k), drop: 12) { net in
                    net.doneRate = 35
                    net.devices[k % players].policy = .flaky(players == 2 ? 30 : 20)
                }
            }
        }
        report("dumps", s)
        XCTAssertGreaterThan(s.dumps, 5)
        XCTAssertGreaterThan(s.dumpDone, 0, "Done tapped")
        XCTAssertGreaterThan(s.dumpAuto, 0, "Dump ended by itself")
        XCTAssertGreaterThan(s.midDumpWins, 0, "a seat ran out of cards mid-Dump")
        XCTAssertGreaterThan(s.midDumpTimeouts, 0, "a seat timed out mid-Dump")
    }

    /// Idle players: timed out, kicked after 3 strikes; when only one active seat is left it wins (by a claim).
    func testIdlePlayersAreKickedAndTheLastOneStandingWins() throws {
        let s = try measured {
            // 4 seats, two never act: both removed, one of the others wins.
            let a = try simulate(PileUpRules.self, PileUpGame.descriptor, players: 4, seed: 11, drop: 15) { net in
                net.devices[1].policy = .idle; net.devices[3].policy = .idle
            }
            XCTAssertEqual(a.final.removed, [false, true, false, true])
            XCTAssertTrue([0, 2].contains(a.final.winner ?? -1))
            for seat in [1, 3] {
                let t = a.record.moves.indices.filter { a.record.moves[$0].s == seat }
                XCTAssertEqual(t.count, 3, "exactly 3 timeouts, then skipped forever")
                XCTAssertTrue(t.allSatisfy { R.isTimeout(a.record.moves[$0].m) })
                for i in t { XCTAssertGreaterThanOrEqual(a.record.times[i], (i == 0 ? a.record.startTime! : a.record.times[i - 1]) + puT) }
            }
            // 3 and 2 seats where everyone else idles: the last player standing wins.
            for (players, seed) in [(3, UInt64(12)), (2, 13), (2, 14)] {
                let o = try simulate(PileUpRules.self, PileUpGame.descriptor, players: players, seed: seed, drop: 15) { net in
                    for d in net.devices.dropFirst() { d.policy = .idle }
                }
                XCTAssertEqual(o.final.winner, 0)
                if !o.final.hands[0].isEmpty {
                    XCTAssertEqual(o.final.activeSeats, [0], "won as the last one standing")
                    XCTAssertTrue(R.isTimeout(o.record.moves.last!.m), "the final claim alone ended the match")
                }
            }
        }
        report("idle + kicks", s)
        XCTAssertGreaterThanOrEqual(s.kicks, 2 + 2 + 1 + 1)
        XCTAssertGreaterThan(s.lastStanding, 0)
    }

    /// Players that always play a few seconds after their deadline race the claims: forks, earliest wins, convergence.
    func testLatePlaysRaceTimeoutClaims() throws {
        let s = try measured {
            for seed in 0..<UInt64(3) {
                let players = 3 + Int(seed)
                try simulate(PileUpRules.self, PileUpGame.descriptor, players: players, seed: 600 + seed, drop: 20) { net in
                    net.devices[1].policy = .late; net.devices[2].policy = .late
                }
            }
        }
        report("late plays", s)
        XCTAssertGreaterThan(s.forks, 0, "late plays lost / won races")
        XCTAssertGreaterThan(s.timeouts, 3)
    }

    /// One device misses almost every live packet and only catches up when its user taps the newest bubble.
    func testADeviceThatMissesManyPacketsCatchesUp() throws {
        let s = try measured {
            for seed in 0..<UInt64(2) {
                let o = try simulate(PileUpRules.self, PileUpGame.descriptor, players: 4, seed: 300 + seed, drop: 10) { net in
                    net.devices[2].dropRate = 90
                    net.devices[2].catchUp = 15_000...45_000
                }
                XCTAssertGreaterThan(o.net.devices[2].caughtUp, 3, "the lagging device caught up by tapping the bubble")
            }
        }
        report("lagging device", s)
        XCTAssertGreaterThan(s.catchUps, 20)
    }

    // MARK: Hand-driven races (no network: deliveries by hand)

    private typealias R = PileUpRules

    private func handNet(_ players: Int, seed: UInt64) throws -> PUSimNet<R> {
        let net = PUSimNet<R>(PileUpGame.descriptor, seed: seed, devices: players, skew: false, suite: suite)
        net.delay = 0...0
        for d in net.devices { d.policy = .idle; d.catchUp = Int.max / 4...Int.max / 4 }
        _ = try XCTUnwrap(net.lobbyAndStart(joiners: players - 1, late: 0, racing: false))
        net.flush()
        for d in net.devices { XCTAssertNotNil(d.session) }
        return net
    }

    private func url(_ d: PUSimDevice<R>) throws -> URL {
        let s = try XCTUnwrap(d.session)
        return try MatchCodec.encode(s.record, finalState: s.current, senderID: d.id)
    }

    /// The seat to act plays (bot) and everyone receives it, until `until` holds.
    private func play(_ net: PUSimNet<R>, until done: (PileUpState) -> Bool) throws {
        for _ in 0..<60 {
            let s = try XCTUnwrap(net.devices[0].session)
            if done(s.current) { return }
            guard case .turn(let seat) = s.phase, let d = net.devices.first(where: { $0.session?.localSeat == seat }),
                  let ds = d.session, let m = ds.liveBotMove() else { XCTFail("no move"); return }
            net.clock.ms = LiveChain<R>.lastTime(ds.record) + 1_000
            let sub = try XCTUnwrap(ds.submitLive(m))
            for st in sub.steps { d.made.insert(PUSimNet<R>.key(ds.record, st.index)) }
            let u = try url(d)
            for o in net.devices where o !== d { net.receive(o, u) }
        }
        XCTFail("condition never reached")
    }

    /// A late play vs a timeout claim for the same seat, in both orders: the earlier entry wins on every device.
    func testLatePlayVersusClaimEarliestWins() throws {
        for lateFirst in [true, false] {
            let net = try handNet(3, seed: lateFirst ? 21 : 22)
            try play(net) { s in s.actions >= 1 && s.dump == nil && s.pick == nil }
            let a = net.devices[0]
            let idle = try XCTUnwrap(a.session?.liveTurn()?.seat)
            let deadline = LiveChain<R>.lastTime(a.session!.record) + puT
            let idleDev = try XCTUnwrap(net.devices.first { $0.session?.localSeat == idle })
            // The claimant: the device whose claim skips only the idle seat.
            net.clock.ms = deadline + 5_000
            let claimer = try XCTUnwrap(net.devices.first { $0.session?.canClaim()?.skipped == [idle] })
            net.clock.ms = deadline + (lateFirst ? 3_000 : 8_000)
            let late = try XCTUnwrap(idleDev.session?.submitLive(try XCTUnwrap(idleDev.session?.liveBotMove())), "a late play is valid")
            for st in late.steps { idleDev.made.insert(PUSimNet<R>.key(idleDev.session!.record, st.index)) }
            net.clock.ms = deadline + 5_000
            let claim = try XCTUnwrap(claimer.session?.submitLive(try XCTUnwrap(claimer.session?.liveBotMove())), "claim + my move")
            XCTAssertEqual(claim.skipped, [idle])
            for st in claim.steps { claimer.made.insert(PUSimNet<R>.key(claimer.session!.record, st.index)) }
            let ul = try url(idleDev), uc = try url(claimer)
            let i = claim.steps[0].index
            XCTAssertEqual(claimer.session?.integrate(ul), lateFirst ? .adopted(at: i, by: idle) : .ignored)
            XCTAssertEqual(idleDev.session?.integrate(uc), lateFirst ? .ignored : .adopted(at: i, by: claimer.session!.localSeat!))
            let third = try XCTUnwrap(net.devices.first { $0 !== claimer && $0 !== idleDev })
            for u in (lateFirst ? [uc, ul] : [ul, uc]) { net.receive(third, u) }
            for d in net.devices {
                XCTAssertEqual(d.session?.record.moves, idleDev.session?.record.moves)
                XCTAssertEqual(d.session?.current, idleDev.session?.current)
                XCTAssertEqual(d.session.map { R.isTimeout($0.record.moves[i].m) }, !lateFirst)
                XCTAssertNil(PileUpEngine.invariantViolation(d.session!.current))
            }
            XCTAssertTrue(net.problems.isEmpty, net.problems.joined(separator: " | "))
        }
    }

    /// Several devices claim at the same moment (different skip chains): one fork wins everywhere, in any order.
    func testTwoDevicesClaimingAtOnceConverge() throws {
        for seed in [UInt64(31), 32, 33] {
            let net = try handNet(4, seed: seed)
            try play(net) { s in s.actions >= 3 && s.dump == nil && s.pick == nil }
            let base = try XCTUnwrap(net.devices[0].session?.record)
            net.clock.ms = LiveChain<R>.lastTime(base) + 2 * puT + 400
            var urls: [URL] = []
            for d in net.devices {
                guard let s = d.session, s.canClaim() != nil, let m = s.liveBotMove(), let sub = s.submitLive(m) else { continue }
                for st in sub.steps { d.made.insert(PUSimNet<R>.key(s.record, st.index)) }
                urls.append(try url(d))
            }
            XCTAssertGreaterThanOrEqual(urls.count, 2, "two devices claimed at once (seed \(seed))")
            net.transcript += urls
            for d in net.devices {
                var order = urls
                for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, Int(net.roll(UInt64(i + 1)))) }
                for u in order { net.receive(d, u) }
            }
            let best = try XCTUnwrap(net.bestChainURL())
            let b = try MatchCodec.decode(try MatchPacket.open(best), as: R.self, descriptor: PileUpGame.descriptor).record
            for d in net.devices {
                XCTAssertEqual(d.session?.record.moves, b.moves, "device \(d.index) on the winning claim (seed \(seed))")
                XCTAssertEqual(d.session?.record.times, b.times)
            }
            XCTAssertTrue(net.problems.isEmpty, net.problems.joined(separator: " | "))
        }
    }

    // MARK: Regressions

    /// Two active seats, the idle seat timed out mid-Dump after dumping a Skip / Reverse: the turn must pass (it used
    /// to come straight back to the idle seat, so no claim was ever possible again and the match hung).
    func testTimeoutMidDumpWithTwoActiveSeatsPassesTheTurn() throws {
        let num = { (c: Int, v: Int) in PileUpCards.ids(.number, color: c, value: v)[0] }
        for last in [PileUpCards.ids(.skip, color: 0)[0], PileUpCards.ids(.reverse, color: 0)[0]] {
            var s = try XCTUnwrap(PileUpEngine.arranged(hands: [[num(1, 2), num(1, 3)], [PileUpCards.firstDump, last, num(0, 3), num(0, 4)]],
                                                        top: num(2, 5), turn: 1))
            s = R.apply(.play(PileUpCards.firstDump, color: 0), by: 1, to: s)
            s = R.apply(.play(last), by: 1, to: s)
            XCTAssertNotNil(s.dump)
            XCTAssertEqual(R.validate(.timeout(claimant: 0), by: 1, in: s), .ok)
            let t = R.apply(.timeout(claimant: 0), by: 1, to: s)
            XCTAssertNil(t.dump)
            XCTAssertEqual(R.phase(of: t), .turn(0), "a timeout passes the turn")
            XCTAssertFalse(t.log.contains { $0.kind == .skipped && $0.seat == 0 }, "nobody was skipped")
            // Through the core: seat 0 can claim seat 1's timeout once it's due.
            let record = MatchRecord<R>(gameID: "pile-up", rulesVersion: 1, matchID: "m", seed: MatchSeed(1), players: ["a", "b"],
                                        options: [:], moves: [], profiles: [], times: [], startTime: 1_000)
            let claim = LiveChain<R>.claim(record, state: s, local: 0, nowMs: 1_000 + puT, live: PileUpGame.descriptor.live!)
            XCTAssertEqual(claim?.skipped, [1])
            XCTAssertEqual(claim.map { R.phase(of: $0.finalState) }, .turn(0))
        }
        // Three seats: the dumped Skip still skips the next seat (unchanged).
        var s = try XCTUnwrap(PileUpEngine.arranged(hands: [[num(1, 2)], [PileUpCards.firstDump, PileUpCards.ids(.skip, color: 0)[0], num(0, 4)], [num(3, 3)]],
                                                    top: num(2, 5), turn: 1))
        s = R.apply(.play(PileUpCards.firstDump, color: 0), by: 1, to: s)
        s = R.apply(.play(PileUpCards.ids(.skip, color: 0)[0]), by: 1, to: s)
        XCTAssertEqual(R.phase(of: R.apply(.timeout(claimant: 2), by: 1, to: s)), .turn(0))
    }
}
