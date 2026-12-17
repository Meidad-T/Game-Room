import Foundation

// LIVE group play memory (docs/specs/LIVE_PLAY.md §2, §4): the lobby G-Set union per match and the latest ACCEPTED
// chain per live match (the packet URL fork choice integrates against — it replaces the `known` stale guard for live
// games). Pruned with the other per-match keys (`liveKinds`).
extension MatchStore {
    /// The union of every lobby packet this device has seen (or made) for `match`.
    public func liveLobby(match: String) -> LiveLobby? {
        guard let d = defaults.data(forKey: prefix + "lobby." + match) else { return nil }
        return try? JSONDecoder().decode(LiveLobby.self, from: d)
    }

    /// Merges `lobby` into the stored union for its match, saves and returns the result.
    @discardableResult
    public func mergeLiveLobby(_ lobby: LiveLobby) -> LiveLobby {
        var merged = liveLobby(match: lobby.matchID) ?? lobby
        let changed = merged.merge(lobby)
        if changed || liveLobby(match: lobby.matchID) == nil, let d = try? JSONEncoder().encode(merged) {
            defaults.set(d, forKey: prefix + "lobby." + lobby.matchID)
            touch(lobby.matchID)
            postDidChange(lobby.matchID)
        }
        return merged
    }

    /// The latest accepted chain (signed packet URL) of a started live match, nil before the start / unknown.
    public func liveChainURL(match: String) -> URL? {
        defaults.string(forKey: prefix + "chain." + match).flatMap(URL.init(string:))
    }

    /// Remembers `url` as the accepted chain of `match` (verified, or produced on this device).
    public func saveLiveChain(match: String, url: URL) {
        defaults.set(url.absoluteString, forKey: prefix + "chain." + match)
        touch(match)
        postDidChange(match)
    }

    /// True once this device knows a started chain for `match` (lobby packets for it are ignored from then on).
    public func hasLiveChain(match: String) -> Bool { defaults.string(forKey: prefix + "chain." + match) != nil }

    /// The newest live packet of `match` that arrived while it wasn't on screen (Messages `didReceive` for another
    /// screen, or before the screen was up). UNVERIFIED: only a candidate the live screen integrates (verifies, fork
    /// choice) when it opens or polls — never trusted on its own.
    public func liveInboxURL(match: String) -> URL? {
        defaults.string(forKey: prefix + "inbox." + match).flatMap(URL.init(string:))
    }

    /// Keeps `url` as the inbox candidate of `match` (the newest arrival wins; integration sorts out older chains).
    public func saveLiveInbox(match: String, url: URL) {
        defaults.set(url.absoluteString, forKey: prefix + "inbox." + match)
        touch(match)
    }
}
