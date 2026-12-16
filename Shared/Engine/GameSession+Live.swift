import Foundation

// LIVE group play on this device (docs/specs/LIVE_PLAY.md): opening a chain against the stored one, integrating
// packets that arrive live (extend / ignore / fork choice), timestamped local moves, timeout claims.
// The pure rules of it (clock, claims, fork order) live in `LiveChain`.

/// What happened when a live packet was integrated into the open match.
enum LiveIntegration: Equatable {
    /// Nothing new (older, same, a losing fork, another match).
    case ignored
    /// Their chain = mine + new entries from index `from` (animate them).
    case extended(from: Int)
    /// Their chain won fork choice at `index` (jump to it); `by` = the seat that "was first".
    case adopted(at: Int, by: Seat)
    /// Not accepted (bad packet, or new moves for MY seat that I never made).
    case rejected(MatchError)
}

extension GameSession {
    typealias Decoded = (record: MatchRecord<R>, states: [R.State], info: PacketInfo)

    /// One applied entry (for animation): `states[index] -> states[index + 1]`.
    struct LiveStep {
        var index: Int
        var seat: Seat
        var move: R.Move
        var before: R.State
        var after: R.State
    }

    /// The entries a live submit appended: claimed timeouts first (if any), then the local move.
    struct LiveSubmit {
        var steps: [LiveStep]
        /// Seats skipped by a timeout claim (empty for a plain move).
        var skipped: [Seat]
    }

    var isLive: Bool { descriptor.live != nil }

    static func epochMs(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded(.down)) }
    static func date(ms: Int) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    // MARK: Opening

    /// `.open` for live games: the packet is integrated against the stored chain of this match (fork choice), so
    /// an older bubble just shows the newest chain this device accepted, and a shorter WINNING fork is accepted.
    static func makeLive(_ url: URL, descriptor: GameDescriptor, transport: MatchTransport, store: MatchStore) -> GameSession<R> {
        let incoming: Decoded
        do { incoming = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor) }
        catch { return failed(error, descriptor, transport, store) }
        let id = incoming.record.matchID
        let local = transport.localPlayerID
        let known = store.knownMoveCount(match: id)
        let mySeat = incoming.record.players.firstIndex(of: local)
        func forged() -> GameSession<R> {
            let n = incoming.record.moves.count
            return GameSession(descriptor: descriptor, transport: transport, store: store, record: incoming.record,
                               states: incoming.states, baseCount: n, replayFrom: n, problem: .error(.forgedSeat))
        }

        var chosen = incoming, chosenURL = url, adopted = true
        var divergedAt: Int?
        if let su = store.liveChainURL(match: id),
           let stored = try? MatchCodec.decode(try MatchPacket.open(su), as: R.self, descriptor: descriptor) {
            switch LiveChain<R>.relation(mine: stored.record, theirs: incoming.record) {
            case .incompatible, .mineCovers, .diverge(_, theirsWins: false):
                chosen = stored; chosenURL = su; adopted = false
            case .theirsExtends(let from):
                if let me = mySeat, LiveChain<R>.firstOwnMove(incoming.record, seat: me, from: from) != nil { return forged() }
            case .diverge(let i, theirsWins: true):
                if let me = mySeat, LiveChain<R>.firstOwnMove(incoming.record, seat: me, from: i) != nil { return forged() }
                divergedAt = i
            }
        } else if let me = mySeat, store.liveLobby(match: id)?.contains(local) == true,
                  LiveChain<R>.firstOwnMove(incoming.record, seat: me, from: 0) != nil {
            // I joined on this device but never saw the match start: moves for my seat can't be mine.
            return forged()
        }

        let record = chosen.record, n = record.moves.count
        if adopted { store.saveLiveChain(match: id, url: url) }
        store.noteSeen(match: id, moveCount: n)
        var from = replayStart(record, store: store, known: known, local: local)
        if let i = divergedAt { from = max(min(from, i), n - 16, 0) }
        let s = GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                            states: chosen.states, baseCount: n, replayFrom: from, problem: nil)
        noteVerifiedOpen(chosenURL, chosen, local: local, store: store)
        s.senderLooksModified = chosen.info.senderIntegrityFlags != 0 && chosen.info.senderID != local
        s.noteFriends(packetSender: chosen.info.senderID)
        return s
    }

    /// The host starts a live match from its lobby: `players` = the lobby order (host first, at most `seats`),
    /// `profiles` from the lobby, a start timestamp. Saved as this match's chain. nil if not allowed (not the host,
    /// too few players, not a live game).
    static func startLive(_ lobby: LiveLobby, descriptor: GameDescriptor, transport: MatchTransport, store: MatchStore) -> GameSession<R>? {
        let members = Array(lobby.members.prefix(descriptor.seats))
        guard descriptor.live != nil, !lobby.cancelled, lobby.host == transport.localPlayerID, lobby.gameID == descriptor.id,
              descriptor.seatRange.contains(members.count), !store.hasLiveChain(match: lobby.matchID) else { return nil }
        let start = max(epochMs(transport.now), lobby.created)
        let record = MatchRecord<R>(gameID: descriptor.id, rulesVersion: descriptor.rulesVersion, matchID: lobby.matchID,
                                    seed: lobby.seed, players: members.map(\.id), options: lobby.options, moves: [],
                                    profiles: members.map(\.profile), times: [], startTime: start)
        let s = GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                            states: [R.newMatch(record.setup)], baseCount: 0, replayFrom: 0, problem: nil)
        s.stampLocalProfile(0)
        s.persistLive()
        return s
    }

    // MARK: Clock + claims

    /// The seat to act and when it times out (nil when finished, not live, or read-only).
    func liveTurn() -> (seat: Seat, deadline: Date)? {
        guard let live = descriptor.live, problem == nil, case .turn(let s) = phase else { return nil }
        return (s, Self.date(ms: LiveChain<R>.deadline(record, live: live)))
    }

    /// The timeout claim the local seat may make at `now` (default: the transport's clock), nil if none.
    func canClaim(now: Date? = nil) -> LiveChain<R>.Claim? {
        guard let live = descriptor.live, problem == nil, let seat = record.players.firstIndex(of: transport.localPlayerID) else { return nil }
        return LiveChain<R>.claim(record, state: current, local: seat, nowMs: Self.epochMs(now ?? transport.now), live: live)
    }

    /// A local move in a live match, timestamped with this device's clock (never before the previous entry). When it
    /// isn't my turn but a claim that ends at my seat is due, the timeouts go in first: `[timeouts..., move]`.
    /// Saved as the chain BEFORE it animates. nil if not allowed now.
    func submitLive(_ move: R.Move) -> LiveSubmit? {
        guard descriptor.live != nil, problem == nil, let seat = record.players.firstIndex(of: transport.localPlayerID) else { return nil }
        var claim: LiveChain<R>.Claim?
        if !isLocalTurn {
            guard let c = canClaim(), !c.endsMatch else { return nil }
            claim = c
        }
        let base = claim?.finalState ?? current
        guard R.phase(of: base) == .turn(seat), R.validate(move, by: seat, in: base) == .ok else { return nil }
        var steps = claim.map(appendClaim) ?? []
        let before = current, after = R.apply(move, by: seat, to: before)
        record.moves.append(SeatedMove(seat: seat, move: move))
        record.times.append(max(Self.epochMs(transport.now), LiveChain<R>.lastTime(record)))
        states.append(after)
        steps.append(LiveStep(index: record.moves.count - 1, seat: seat, move: move, before: before, after: after))
        stampLocalProfile(seat)
        persistLive()
        return LiveSubmit(steps: steps, skipped: claim?.skipped ?? [])
    }

    /// Submits a due claim that ENDS the match by itself (e.g. the last other player was removed): no local move.
    func submitClaim() -> LiveSubmit? {
        guard let seat = record.players.firstIndex(of: transport.localPlayerID), let c = canClaim(), c.endsMatch else { return nil }
        let steps = appendClaim(c)
        stampLocalProfile(seat)
        persistLive()
        return LiveSubmit(steps: steps, skipped: c.skipped)
    }

    private func appendClaim(_ c: LiveChain<R>.Claim) -> [LiveStep] {
        var steps: [LiveStep] = []
        for (j, e) in c.entries.enumerated() {
            let before = current
            record.moves.append(e)
            record.times.append(c.times[j])
            states.append(c.states[j])
            steps.append(LiveStep(index: record.moves.count - 1, seat: e.s, move: e.m, before: before, after: c.states[j]))
        }
        return steps
    }

    /// A bot move for the local seat: on my turn, or after the due claim (Lab bots, tests). nil if neither.
    func liveBotMove() -> R.Move? {
        guard let seat = record.players.firstIndex(of: transport.localPlayerID) else { return nil }
        let base: R.State
        if isLocalTurn { base = current } else if let c = canClaim(), !c.endsMatch { base = c.finalState } else { return nil }
        var rng = SeededRandom(seed: record.seed, stream: 0xB07_0000 &+ UInt64(record.moves.count))
        return R.botMove(for: seat, in: base, rng: &rng)
    }

    /// Saves the current record as this match's accepted chain (after every local entry, before it animates).
    func persistLive() {
        guard let url = try? MatchCodec.encode(record, finalState: current, senderID: transport.localPlayerID) else { return }
        store.saveLiveChain(match: record.matchID, url: url)
        store.noteSeen(match: record.matchID, moveCount: record.moves.count)
    }

    // MARK: Live receive

    /// Integrates a packet from another device (docs/specs/LIVE_PLAY.md §4): extends my chain -> take the new
    /// entries; mine covers theirs -> ignore; diverge -> fork choice (earliest entry, then smaller hash). Never
    /// accepts NEW non-timeout moves for my seat that I didn't make (`.forgedSeat`); anyone may claim my timeout.
    func integrate(_ url: URL) -> LiveIntegration {
        guard descriptor.live != nil, problem == nil else { return .ignored }
        let incoming: Decoded
        do { incoming = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor) }
        catch { return .rejected((error as? MatchError) ?? .badPacket("unreadable")) }
        guard incoming.record.matchID == record.matchID else { return .ignored }
        let me = record.players.firstIndex(of: transport.localPlayerID)
        switch LiveChain<R>.relation(mine: record, theirs: incoming.record) {
        case .incompatible, .mineCovers, .diverge(_, theirsWins: false):
            return .ignored
        case .theirsExtends(let from):
            if let me, LiveChain<R>.firstOwnMove(incoming.record, seat: me, from: from) != nil { return .rejected(.forgedSeat) }
            adopt(incoming, url)
            return .extended(from: from)
        case .diverge(let i, theirsWins: true):
            if let me, LiveChain<R>.firstOwnMove(incoming.record, seat: me, from: i) != nil { return .rejected(.forgedSeat) }
            adopt(incoming, url)
            return .adopted(at: i, by: LiveChain<R>.actor(record, i))
        }
    }

    private func adopt(_ d: Decoded, _ url: URL) {
        record = d.record
        states = d.states
        baseCount = record.moves.count
        replayFrom = min(replayFrom, record.moves.count)
        store.saveLiveChain(match: record.matchID, url: url)
        store.noteSeen(match: record.matchID, moveCount: record.moves.count)
        Self.noteVerifiedOpen(url, d, local: transport.localPlayerID, store: store)
        if d.info.senderIntegrityFlags != 0, d.info.senderID != transport.localPlayerID { senderLooksModified = true }
        noteFriends(packetSender: d.info.senderID)
    }
}
