import Foundation

// Watched counts, the live-bubble summary cache and the friend's client capability (FLOW lane).
// All display-only: `known` (MatchStore.swift) stays the one anti-cheat / stale guard.
extension MatchStore {
    /// Posted whenever a known / watched count, a cached bubble summary or a capability changes.
    /// `userInfo["match"]` = the match id. Transcript (live) bubbles re-render on it.
    public static let didChange = Notification.Name("GameRoomMatchStoreDidChange")

    /// Per-match keys of this extension (pruned with the others in `touch`).
    static let liveKinds = ["watched.", "cap.", "lobby.", "chain.", "inbox."]
    /// Cached bubble summaries kept (newest first out of the index when over).
    static let maxBubbleSummaries = 160

    func postDidChange(_ match: String) {
        let post = { NotificationCenter.default.post(name: MatchStore.didChange, object: self, userInfo: ["match": match]) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }

    // MARK: Watched (replay start + the bubble's "watched" state)

    /// How many moves of this match this phone has WATCHED (its opening replay finished, or the moves were played
    /// here). Monotonic. Falls back to `knownMoveCount` for matches tracked before watched counts existed.
    public func watchedMoveCount(match: String) -> Int {
        storedWatchedCount(match: match) ?? knownMoveCount(match: match)
    }

    /// The stored watched count, nil if this match never stored one.
    func storedWatchedCount(match: String) -> Int? { defaults.object(forKey: prefix + "watched." + match) as? Int }

    /// Records watched moves (never goes down). The first call for a match also pins the fallback value.
    public func noteWatched(match: String, moveCount: Int) {
        let k = prefix + "watched." + match
        let stored = storedWatchedCount(match: match)
        guard stored == nil || moveCount > stored! else { return }
        defaults.set(max(moveCount, 0), forKey: k)
        touch(match)
        postDidChange(match)
    }

    // MARK: Friend's client capability

    /// The highest client capability (`LiveBubbles.capability`) the OTHER player's app declared in this match
    /// (0 = unknown / older app). Decides whether my next turn may go out as a live bubble.
    public func peerCapability(match: String) -> Int { defaults.integer(forKey: prefix + "cap." + match) }

    /// Call with the capability of a packet sent by someone else (never my own).
    public func notePeerCapability(match: String, _ capability: Int) {
        let k = prefix + "cap." + match
        guard capability > defaults.integer(forKey: k) else { return }
        defaults.set(capability, forKey: k)
        touch(match)
        postDidChange(match)
    }

    // MARK: Bubble summary cache (by packet tag)

    /// The verified summary of the message with signature tag `tag`, if this phone built one.
    public func bubbleSummary(tag: String) -> LiveBubbleSummary? {
        guard let d = defaults.data(forKey: prefix + "bubble." + tag) else { return nil }
        return try? JSONDecoder().decode(LiveBubbleSummary.self, from: d)
    }

    /// Saves a summary built from verified (or locally produced) data. Keeps the newest `maxBubbleSummaries`.
    public func saveBubbleSummary(_ s: LiveBubbleSummary) {
        guard !s.tag.isEmpty, s.tag.count <= 64, bubbleSummary(tag: s.tag) != s,
              let d = try? JSONEncoder().encode(s) else { return }
        defaults.set(d, forKey: prefix + "bubble." + s.tag)
        var index = defaults.stringArray(forKey: prefix + "bubbleIndex") ?? []
        index.removeAll { $0 == s.tag }
        index.append(s.tag)
        if index.count > Self.maxBubbleSummaries {
            for old in index.prefix(index.count - Self.maxBubbleSummaries) { defaults.removeObject(forKey: prefix + "bubble." + old) }
            index = Array(index.suffix(Self.maxBubbleSummaries))
        }
        defaults.set(index, forKey: prefix + "bubbleIndex")
        postDidChange(s.matchID)
    }
}
