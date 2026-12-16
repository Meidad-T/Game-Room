import Foundation

// Turn-flow helpers (FLOW lane): where the opening replay starts, the watched count, the unsent-turn
// reconciliation (replay-bug hardening) and the live-bubble summary cache.
extension GameSession {
    /// First state index the opening replay animates from: what this phone hasn't WATCHED yet (capped at 16 moves),
    /// and never the local seat's own moves (they were played here). `known` = the known count before this open
    /// (the watched fallback for matches tracked before watched counts existed; pinned here so closing mid-replay
    /// replays again next time). Display only: verification, `known`, the pending lock and stale checks don't use it.
    static func replayStart(_ record: MatchRecord<R>, store: MatchStore, known: Int, local: String) -> Int {
        let n = record.moves.count
        let watched = store.storedWatchedCount(match: record.matchID) ?? known
        store.noteWatched(match: record.matchID, moveCount: watched)
        var from = min(n, max(watched, n - 16))
        if let me = record.players.firstIndex(of: local), let last = record.moves.lastIndex(where: { $0.s == me }) {
            from = max(from, last + 1)
        }
        return max(0, min(from, n))
    }

    /// Replay-bug hardening, run before the forged-seat check. If our unsent (pending) turn is a prefix of the
    /// incoming record, the friend received exactly what we played: `known` advances to it and the lock clears
    /// (fixes a false "Move rejected" when Messages never reported the send). Returns true when the incoming
    /// moves for OUR seat after the pending's base differ from what we played (=> `.forgedSeat`). Never less
    /// strict than the plain checks: `known` only moves over moves verified equal to our own.
    static func pendingContradicts(_ record: MatchRecord<R>, local: String, descriptor: GameDescriptor, store: MatchStore) -> Bool {
        guard let p = store.pending(match: record.matchID), let pu = URL(string: p.url),
              let mine = try? MatchCodec.decode(try MatchPacket.open(pu), as: R.self, descriptor: descriptor) else { return false }
        let b = p.baseCount, played = mine.record.moves, incoming = record.moves
        guard played.count > b, incoming.count > b else { return false }
        func compact(_ m: ArraySlice<SeatedMove<R.Move>>) -> [SeatedMove<R.Move>] {
            m.map { SeatedMove(seat: $0.s, move: R.wireCompacted($0.m)) }
        }
        if incoming.count >= played.count, compact(incoming.prefix(played.count)) == compact(played[...]) {
            store.noteSeen(match: record.matchID, moveCount: played.count)
            store.noteWatched(match: record.matchID, moveCount: played.count)
            store.clearPending(match: record.matchID)
            return false
        }
        guard let seat = mine.record.players.firstIndex(of: local) else { return false }
        return compact(incoming[b...]).filter { $0.s == seat } != compact(played[b...]).filter { $0.s == seat }
    }

    /// A verified `.open`: remember the friend's client capability and cache this message's bubble summary
    /// (so its transcript bubble never has to replay). `watched`: also mark that many moves watched.
    static func noteVerifiedOpen(_ url: URL, _ decoded: (record: MatchRecord<R>, states: [R.State], info: PacketInfo),
                                 local: String, store: MatchStore, watched: Int? = nil) {
        let id = decoded.record.matchID
        if let w = watched { store.noteWatched(match: id, moveCount: w) }
        if decoded.info.senderID != local { store.notePeerCapability(match: id, decoded.info.senderCapability) }
        guard let tag = MatchPacket.tag(in: url) else { return }
        store.saveBubbleSummary(LiveBubbleSummary(record: decoded.record, final: decoded.states[decoded.states.count - 1],
                                                  senderID: decoded.info.senderID,
                                                  senderCapability: decoded.info.senderCapability, tag: tag))
    }

    /// The host calls this when the opening replay finished (or was skipped) or there was nothing to replay:
    /// every DELIVERED move of this record has been watched on this phone (unsent local moves aren't in the chat
    /// yet; `markDelivered` covers them). A finished match counts toward records here, once it has been watched.
    func noteWatchedAll() {
        guard problem == nil, baseCount > 0 else { return }
        store.noteWatched(match: record.matchID, moveCount: baseCount)
        if !hasUnsentMoves, case .finished(let result) = phase { countFinish(result) }
    }

    /// The sender's own bubble summary for the packet `url` it is about to send (cached by tag).
    func cacheOwnSummary(_ url: URL) -> LiveBubbleSummary? {
        guard let tag = MatchPacket.tag(in: url) else { return nil }
        let s = LiveBubbleSummary(record: record, final: current, senderID: transport.localPlayerID,
                                  senderCapability: LiveBubbles.capability, tag: tag)
        store.saveBubbleSummary(s)
        return s
    }
}
