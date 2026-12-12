import Foundation

/// Local, per-device memory about matches. Tiny and UserDefaults-backed (works inside the extension).
///
/// Anti-cheat duties:
///  - `pending`: the moment a player makes a move it is saved here BEFORE it animates. Closing the
///    game and reopening the message restores the move — you can't "redo" a bad shot by not sending.
///  - `known`: the longest move log we've seen per match. Opening an OLDER bubble of the same match
///    (to replay from an earlier position) is refused.
public final class MatchStore {
    public static let shared = MatchStore()

    private let defaults: UserDefaults
    private let prefix: String
    private let maxTracked = 400
    /// Unsent turns older than this stop blocking a fresh match of the same game.
    public var pendingLifetime: TimeInterval = 6 * 3600

    public init(defaults: UserDefaults = .standard, prefix: String = "gr.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    // MARK: Known move counts

    public func knownMoveCount(match: String) -> Int { defaults.integer(forKey: prefix + "known." + match) }

    public func noteSeen(match: String, moveCount: Int) {
        let k = prefix + "known." + match
        if moveCount > defaults.integer(forKey: k) { defaults.set(moveCount, forKey: k) }
        touch(match)
    }

    // MARK: Pending (unsent) turns

    public struct Pending: Codable, Equatable {
        public var matchID: String
        public var gameID: String
        public var conversation: String
        /// Move count of the message this turn started from (0 for a brand-new match).
        public var baseCount: Int
        /// Full packet URL including the unsent local moves.
        public var url: String
        public var savedAt: Date
    }

    public func pending(match: String) -> Pending? {
        guard let d = defaults.data(forKey: prefix + "pending." + match) else { return nil }
        return try? JSONDecoder().decode(Pending.self, from: d)
    }

    public func savePending(_ p: Pending) {
        if let d = try? JSONEncoder().encode(p) { defaults.set(d, forKey: prefix + "pending." + p.matchID) }
        var index = pendingIndex()
        index.removeAll { $0 == p.matchID }
        index.append(p.matchID)
        defaults.set(Array(index.suffix(50)), forKey: prefix + "pendingIndex")
        touch(p.matchID)
    }

    public func clearPending(match: String) {
        defaults.removeObject(forKey: prefix + "pending." + match)
        defaults.set(pendingIndex().filter { $0 != match }, forKey: prefix + "pendingIndex")
    }

    /// An unsent turn for this game in this conversation, if one is still fresh.
    public func unsentTurn(game: String, conversation: String) -> Pending? {
        for id in pendingIndex().reversed() {
            guard let p = pending(match: id) else { continue }
            if p.gameID == game, p.conversation == conversation, Date().timeIntervalSince(p.savedAt) < pendingLifetime {
                return p
            }
        }
        return nil
    }

    private func pendingIndex() -> [String] { defaults.stringArray(forKey: prefix + "pendingIndex") ?? [] }

    /// Call when a turn message was actually sent (Messages `didStartSending`, or the Lab hand-over).
    public func confirmSent(_ url: URL) {
        guard let peek = MatchPacket.peek(url) else { return }
        noteSeen(match: peek.matchID, moveCount: peek.moveCount)
        if let p = pending(match: peek.matchID), let pu = URL(string: p.url), MatchPacket.peek(pu)?.moveCount ?? 0 <= peek.moveCount {
            clearPending(match: peek.matchID)
        }
    }

    // MARK: Stats (only from verified, finished matches)

    public struct Record: Codable, Equatable { public var wins = 0, losses = 0, draws = 0 }

    public func record(game: String) -> Record {
        guard let d = defaults.data(forKey: prefix + "stats." + game),
              let r = try? JSONDecoder().decode(Record.self, from: d) else { return Record() }
        return r
    }

    /// Counts a finished match once.
    public func recordFinish(game: String, match: String, result: MatchResult, localSeat: Seat?) {
        guard let seat = localSeat else { return }
        let k = prefix + "done." + match
        guard !defaults.bool(forKey: k) else { return }
        defaults.set(true, forKey: k)
        var r = record(game: game)
        switch result {
        case .draw: r.draws += 1
        case .win(let w): if w == seat { r.wins += 1 } else { r.losses += 1 }
        }
        if let d = try? JSONEncoder().encode(r) { defaults.set(d, forKey: prefix + "stats." + game) }
    }

    // MARK: Pruning

    private func touch(_ match: String) {
        var list = defaults.stringArray(forKey: prefix + "tracked") ?? []
        list.removeAll { $0 == match }
        list.append(match)
        if list.count > maxTracked {
            for old in list.prefix(list.count - maxTracked) {
                for kind in ["known.", "pending.", "done."] { defaults.removeObject(forKey: prefix + kind + old) }
            }
            list = Array(list.suffix(maxTracked))
        }
        defaults.set(list, forKey: prefix + "tracked")
    }

    /// Test helper: wipes everything with this store's prefix.
    public func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
    }
}
