import Foundation

/// Defaults for the records part of `MatchTransport` (containers that don't know the chat keep working).
extension MatchTransport {
    public var chatKey: String { conversationKey }
    public var remotePlayerIDs: [String] { [] }
    public var openedMessageSenderID: String? { nil }
    public var countsRecords: Bool { true }
}

/// Records + the friend-profile cache, from the session's point of view. Rules of the road:
///  - a finished match counts once (`RecordBook` dedupes by match id): at `markDelivered` when I finish it, once
///    their final move has been WATCHED when they do (`noteWatchedAll`, so the drawer never spoils the replay;
///    re-opening my own final bubble is a no-op). Spectators, stale / forged / errored opens never reach these
///    calls (or have no local seat).
///  - the friend cache is DISPLAY ONLY: `displayProfile(for:)` may show a friend's last known profile on a seat
///    nobody has claimed yet (1:1 chats), but packets only ever carry what each player stamped into their own seat.
extension GameSession {
    /// This finished match as the local player's record entry (nil for spectators, problems, or a container that
    /// doesn't count — the Lab's Player 2).
    func finishedForRecords(_ result: MatchResult) -> RecordBook.Finish? {
        guard transport.countsRecords, problem == nil, let seat = localSeat else { return nil }
        let me = transport.localPlayerID
        let opponents = record.players.enumerated()
            .filter { $0.offset != seat && !$0.element.isEmpty && $0.element != me }
            .map(\.element)
        return RecordBook.Finish(gameID: descriptor.id, matchID: record.matchID,
                                 outcome: RecordBook.Outcome(result, localSeat: seat),
                                 opponents: opponents, chat: transport.chatKey)
    }

    /// Counts the finished match (once) toward this device's records.
    func countFinish(_ result: MatchResult) {
        guard let f = finishedForRecords(result) else { return }
        store.records.record(f)
    }

    /// After a verified open: remember the other players' profiles and who they are in this chat.
    func noteFriends(packetSender: String?) {
        guard transport.countsRecords, problem == nil else { return }
        store.records.notePlayers(players: record.players,
                                  profiles: record.players.indices.map { record.profile(of: $0) },
                                  local: transport.localPlayerID, chat: transport.chatKey,
                                  remotes: transport.remotePlayerIDs, senderRemote: transport.openedMessageSenderID,
                                  senderPlayer: packetSender, holdsSeat: localSeat != nil)
    }

    /// Profile to DISPLAY for a seat: `profile(for:)`, except that the one unclaimed seat of a match I play in a
    /// 1:1 chat shows the friend's last known profile (their name + avatar before they've even opened it).
    /// Never written into the record: `stampLocalProfile` only ever writes my own seat.
    func displayProfile(for seat: Seat) -> String {
        let own = profile(for: seat)
        guard transport.countsRecords, problem == nil, let mine = localSeat, seat != mine,
              seat >= 0, seat < record.players.count, record.players[seat].isEmpty,
              record.players.filter(\.isEmpty).count == 1,
              let hint = store.records.friendHint(chat: transport.chatKey, remotes: transport.remotePlayerIDs)
        else { return own }
        return hint
    }

    /// For the result card: my record in this game against the (single) opponent, including this match, and the
    /// opponent's seat. nil for spectators, no-opponent matches, or when records aren't counted here.
    func recordLine() -> (record: WinLoss, opponentSeat: Seat)? {
        guard case .finished(let result) = phase, let f = finishedForRecords(result), f.opponents.count == 1,
              let seat = record.players.firstIndex(of: f.opponents[0]) else { return nil }
        return (store.records.preview(f, opponent: f.opponents[0]), seat)
    }
}
