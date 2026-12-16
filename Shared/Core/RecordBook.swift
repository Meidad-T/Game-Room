import Foundation
import CryptoKit

/// Wins, losses and draws.
public struct WinLoss: Codable, Equatable {
    public var wins = 0, losses = 0, draws = 0

    public init(wins: Int = 0, losses: Int = 0, draws: Int = 0) {
        self.wins = wins; self.losses = losses; self.draws = draws
    }

    /// Lenient: missing keys count as 0 (also reads the old `MatchStore.Record` blobs, same keys).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wins = max(0, try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0)
        losses = max(0, try c.decodeIfPresent(Int.self, forKey: .losses) ?? 0)
        draws = max(0, try c.decodeIfPresent(Int.self, forKey: .draws) ?? 0)
    }

    public var played: Int { wins + losses + draws }

    public mutating func add(_ o: RecordBook.Outcome) {
        switch o {
        case .win: wins += 1
        case .loss: losses += 1
        case .draw: draws += 1
        }
    }

    public static func + (a: WinLoss, b: WinLoss) -> WinLoss {
        WinLoss(wins: a.wins + b.wins, losses: a.losses + b.losses, draws: a.draws + b.draws)
    }

    /// "5–3", or "5–3–1" when there are draws (en dashes; wins first).
    public var short: String { draws > 0 ? "\(wins)–\(losses)–\(draws)" : "\(wins)–\(losses)" }

    /// "5 wins, 3 losses, 1 draw" (VoiceOver).
    public var spoken: String {
        func n(_ v: Int, _ one: String, _ many: String) -> String { "\(v) \(v == 1 ? one : many)" }
        var parts = [n(wins, "win", "wins"), n(losses, "loss", "losses")]
        if draws > 0 { parts.append(n(draws, "draw", "draws")) }
        return parts.joined(separator: ", ")
    }
}

/// This device's win/loss records — lifetime per game, per chat and per opponent — plus a display-only cache of
/// the last profile (avatar + name) each friend sent us. Pure Foundation; stored as a few JSON blobs in one
/// `UserDefaults` (the App Group for the real book, so the home-screen app can show it). Main thread only.
///
/// Counting rules live in `GameSession` (each finished match counts once: at `markDelivered` when I finish it,
/// once watched when they do; spectators / stale / forged / errored opens never count). Every id that comes from a
/// packet is bounded (<= 64 characters) and every table is capped, so storage stays small forever.
public final class RecordBook {
    /// Posted (main thread) after anything changed, and by `reloadFromStore()`.
    public static let didChange = Notification.Name("GameRoomRecordBookDidChange")

    /// The real book: App Group defaults (shared with the home-screen app), migrating the extension's old
    /// `gr.stats.<game>` / `gr.done.<match>` keys once.
    public static let shared = RecordBook(defaults: SharedDefaults.store, prefix: "gr.rec.", legacy: (.standard, "gr."))

    public enum Outcome: String, Codable {
        case win, loss, draw

        /// The result as seen from `localSeat`.
        public init(_ result: MatchResult, localSeat: Seat) {
            switch result {
            case .draw: self = .draw
            case .win(let s): self = s == localSeat ? .win : .loss
            }
        }
    }

    /// One finished match from the local player's point of view.
    public struct Finish: Equatable {
        public var gameID: String
        public var matchID: String
        public var outcome: Outcome
        /// Packet player ids of the other claimed seats (not mine, not empty).
        public var opponents: [String]
        /// `RecordBook.chatKey` of the chat it was played in ("" = unknown).
        public var chat: String

        public init(gameID: String, matchID: String, outcome: Outcome, opponents: [String], chat: String) {
            self.gameID = gameID; self.matchID = matchID; self.outcome = outcome
            self.opponents = opponents; self.chat = chat
        }
    }

    public struct Chat: Codable, Equatable {
        public var total = WinLoss()
        public var games: [String: WinLoss] = [:]
        /// Player ids I've played with in this chat, newest last (<= `maxRecent`).
        public var recent: [String] = []
        /// Last time anything about this chat was written (finished match or opened turn).
        public var updated = Date.distantPast
    }

    public struct Rival: Codable, Equatable {
        public var total = WinLoss()
        public var games: [String: WinLoss] = [:]
        public var lastPlayed = Date.distantPast
    }

    /// The last profile a player sent us (`PlayerProfile` wire string, "" = they have none).
    public struct Person: Codable, Equatable {
        public var profile: String
        public var seen: Date
    }

    /// Remote participant id (this device's id for a contact) -> that contact's packet player id.
    struct Link: Codable, Equatable {
        var player: String
        var seen: Date
    }

    /// A row for the home screen's Rivals card: one person (rows with an identical profile are merged — the same
    /// friend on two devices).
    public struct RivalSummary: Equatable {
        public var ids: [String]
        public var profile: String
        public var record: WinLoss
        /// Per game (merged rows add up).
        public var games: [String: WinLoss]
        public var lastPlayed: Date
    }

    public static let maxChats = 100
    public static let maxRivals = 300
    public static let maxPeople = 300
    public static let maxLinks = 300
    public static let maxCounted = 2000
    public static let maxRecent = 8
    public static let maxIDLength = 64

    private let defaults: UserDefaults
    private let prefix: String
    private let legacy: (defaults: UserDefaults, prefix: String)?

    private var loaded = false
    private var games: [String: WinLoss] = [:]
    private var chats: [String: Chat] = [:]
    private var rivals: [String: Rival] = [:]
    private var people: [String: Person] = [:]
    private var links: [String: Link] = [:]
    private var counted: [String] = []
    private var countedSet: Set<String> = []

    /// `legacy`: where the old `MatchStore` stats lived (`<prefix>stats.<game>` blobs + `<prefix>done.<match>`
    /// flags). They're copied in once; the "migrated" flag is kept in the legacy defaults, so each process that
    /// owns old keys migrates its own (the home-screen app has none).
    public init(defaults: UserDefaults, prefix: String, legacy: (UserDefaults, String)? = nil) {
        self.defaults = defaults
        self.prefix = prefix
        self.legacy = legacy.map { (defaults: $0.0, prefix: $0.1) }
    }

    /// One key per chat: a hash of my id + the chat's SORTED remote ids (order-independent; differs for 1:1 vs
    /// group and per member set). The local id alone is the same in every chat on a device, so it can't be it.
    /// 35 characters.
    public static func chatKey(local: String, remotes: [String]) -> String {
        let members = Set(remotes.map { $0.lowercased() }).sorted()
        let text = local.lowercased() + "|" + members.joined(separator: ",")
        let digest = SHA256.hash(data: Data(text.utf8))
        return "c1." + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Counting

    /// Counts a finished match once. Returns false if it was already counted (or its ids are unusable).
    @discardableResult
    public func record(_ f: Finish) -> Bool {
        ensureLoaded()
        guard Self.usable(f.matchID), Self.usable(f.gameID), !countedSet.contains(f.matchID) else { return false }
        insertCounted(f.matchID)
        let now = Date()
        games[f.gameID, default: WinLoss()].add(f.outcome)
        let opponents = Self.unique(f.opponents.filter(Self.usable))
        if Self.usable(f.chat) {
            var c = chats[f.chat] ?? Chat()
            c.total.add(f.outcome)
            c.games[f.gameID, default: WinLoss()].add(f.outcome)
            c.noteRecent(opponents)
            c.updated = now
            chats[f.chat] = c
            Self.prune(&chats, max: Self.maxChats) { $0.updated }
        }
        for id in opponents {
            var r = rivals[id] ?? Rival()
            r.total.add(f.outcome)
            r.games[f.gameID, default: WinLoss()].add(f.outcome)
            r.lastPlayed = now
            rivals[id] = r
        }
        Self.prune(&rivals, max: Self.maxRivals) { $0.lastPlayed }
        save(games: true, chats: true, rivals: true, counted: true)
        notify()
        return true
    }

    public func isCounted(_ matchID: String) -> Bool { ensureLoaded(); return countedSet.contains(matchID) }

    /// The per-game record against `opponent`, including `f` if it isn't counted yet (the result card shows the
    /// same numbers before and after Send).
    public func preview(_ f: Finish, opponent: String) -> WinLoss {
        ensureLoaded()
        var r = rivals[opponent]?.games[f.gameID] ?? WinLoss()
        if !countedSet.contains(f.matchID) { r.add(f.outcome) }
        return r
    }

    // MARK: Reading

    public func lifetime(game: String) -> WinLoss { ensureLoaded(); return games[game] ?? WinLoss() }
    public var lifetimeByGame: [String: WinLoss] { ensureLoaded(); return games }
    /// Every game together. (Migrated old stats have no chat / opponent breakdown, so this can exceed the sums of
    /// the chat and rival records.)
    public var total: WinLoss { ensureLoaded(); return games.values.reduce(WinLoss(), +) }
    public func chat(_ key: String) -> Chat? { ensureLoaded(); return chats[key] }
    public func rival(_ playerID: String) -> Rival? { ensureLoaded(); return rivals[playerID] }
    public func person(_ playerID: String) -> Person? { ensureLoaded(); return people[playerID] }

    /// The people I've finished games with, most recent first, merged by identical profile. Only people whose
    /// last profile has an avatar or a name (a faceless "Friend" row says nothing).
    public func recentRivals(limit: Int) -> [RivalSummary] {
        ensureLoaded()
        var rows: [RivalSummary] = []
        var byProfile: [String: Int] = [:]
        for (id, r) in rivals.sorted(by: { $0.value.lastPlayed > $1.value.lastPlayed }) where r.total.played > 0 {
            guard let p = people[id]?.profile, !p.isEmpty else { continue }
            if let i = byProfile[p] {
                rows[i].ids.append(id)
                rows[i].record = rows[i].record + r.total
                rows[i].games.merge(r.games, uniquingKeysWith: +)
            } else {
                byProfile[p] = rows.count
                rows.append(RivalSummary(ids: [id], profile: p, record: r.total, games: r.games, lastPlayed: r.lastPlayed))
            }
        }
        return Array(rows.prefix(max(0, limit)))
    }

    // MARK: Friend cache (display only — never written into a packet)

    /// Learns who's who from a verified match that was just opened. `players` / `profiles` by seat;
    /// `holdsSeat` = I play in it (spectators only teach `people` and the remote map); `senderRemote` = the
    /// opened message's `senderParticipantIdentifier`, `senderPlayer` = the packet's sender player id.
    public func notePlayers(players: [String], profiles: [String], local: String, chat: String, remotes: [String],
                            senderRemote: String?, senderPlayer: String?, holdsSeat: Bool) {
        ensureLoaded()
        let now = Date()
        let others = Self.unique(players.filter { Self.usable($0) && $0 != local })
        guard !others.isEmpty else { return }
        for (seat, id) in players.enumerated() where others.contains(id) {
            let p = seat < profiles.count ? profiles[seat] : ""
            // "" is stored too: a friend who removed their avatar stops being shown.
            people[id] = Person(profile: p.count <= Self.maxIDLength ? p : "", seen: now)
        }
        Self.prune(&people, max: Self.maxPeople) { $0.seen }
        var touchedChats = false
        if holdsSeat, Self.usable(chat) {
            var c = chats[chat] ?? Chat()
            c.noteRecent(others)
            c.updated = now
            chats[chat] = c
            Self.prune(&chats, max: Self.maxChats) { $0.updated }
            touchedChats = true
        }
        let members = Self.unique(remotes.filter(Self.usable))
        // A 1:1 chat: the only other person is the only other player.
        if members.count == 1, others.count == 1 { links[members[0]] = Link(player: others[0], seen: now) }
        // Any chat: the message's sender is the packet's sender (this is how group chats teach us who is who).
        if let r = senderRemote, Self.usable(r), let sp = senderPlayer, sp != local, others.contains(sp),
           members.isEmpty || members.contains(r) {
            links[r] = Link(player: sp, seen: now)
        }
        Self.prune(&links, max: Self.maxLinks) { $0.seen }
        save(chats: touchedChats, people: true, links: true)
        notify()
    }

    /// The friend's packet player id in a 1:1 chat (nil in groups or when unknown): learned from the remote map
    /// (also from group chats — remote ids are per contact), else the last person I played in this chat.
    public func friendID(chat: String, remotes: [String]) -> String? {
        ensureLoaded()
        let members = Self.unique(remotes.filter(Self.usable))
        guard members.count == 1 else { return nil }
        if let l = links[members[0]] { return l.player }
        return chats[chat]?.recent.last
    }

    /// The profile to pre-fill the open seat with in a 1:1 chat (nil = none known or they cleared it).
    public func friendHint(chat: String, remotes: [String]) -> String? {
        guard let id = friendID(chat: chat, remotes: remotes), let p = people[id]?.profile, !p.isEmpty else { return nil }
        return p
    }

    /// Who a chat member (remote participant id) is, if a verified match taught us: their packet player id + last
    /// known profile ("" = none). Display only (live lobby "Waiting…" spots).
    public func knownPerson(remote: String) -> (id: String, profile: String)? {
        ensureLoaded()
        guard let l = links[remote] else { return nil }
        return (l.player, people[l.player]?.profile ?? "")
    }

    /// Up to `limit` known profiles of the people I've played in this chat, newest first ("" = known, no profile).
    public func recentProfiles(chat: String, limit: Int) -> [(id: String, profile: String)] {
        ensureLoaded()
        guard let c = chats[chat] else { return [] }
        return c.recent.reversed().prefix(max(0, limit)).map { ($0, people[$0]?.profile ?? "") }
    }

    // MARK: Store

    /// The other process (Messages) may have written new records: drop the cache and announce.
    public func reloadFromStore() {
        loaded = false
        notify()
    }

    /// Test / Lab helper: wipes this book.
    public func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
        loaded = false
        games = [:]; chats = [:]; rivals = [:]; people = [:]; links = [:]; counted = []; countedSet = []
    }

    var countedCount: Int { ensureLoaded(); return counted.count }
    var chatCount: Int { ensureLoaded(); return chats.count }
    var rivalCount: Int { ensureLoaded(); return rivals.count }
    var peopleCount: Int { ensureLoaded(); return people.count }

    private enum Key: String { case games, chats, rivals, people, remotes, counted, migrated }
    private func key(_ k: Key) -> String { prefix + "v1." + k.rawValue }

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        games = load(.games) ?? [:]
        chats = load(.chats) ?? [:]
        rivals = load(.rivals) ?? [:]
        people = load(.people) ?? [:]
        links = load(.remotes) ?? [:]
        counted = Array((load(.counted) ?? [String]()).suffix(Self.maxCounted))
        countedSet = Set(counted)
        migrateIfNeeded()
    }

    private func load<T: Decodable>(_ k: Key) -> T? {
        guard let d = defaults.data(forKey: key(k)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private func store<T: Encodable>(_ value: T, _ k: Key) {
        if let d = try? JSONEncoder().encode(value) { defaults.set(d, forKey: key(k)) }
    }

    private func save(games g: Bool = false, chats c: Bool = false, rivals r: Bool = false, people p: Bool = false,
                      links l: Bool = false, counted n: Bool = false) {
        if g { store(games, .games) }
        if c { store(chats, .chats) }
        if r { store(rivals, .rivals) }
        if p { store(people, .people) }
        if l { store(links, .remotes) }
        if n { store(counted, .counted) }
    }

    private func insertCounted(_ id: String) {
        guard countedSet.insert(id).inserted else { return }
        counted.append(id)
        if counted.count > Self.maxCounted {
            let drop = counted.count - Self.maxCounted
            for old in counted.prefix(drop) { countedSet.remove(old) }
            counted.removeFirst(drop)
        }
    }

    /// Copies the old per-game stats and "already counted" flags in, once.
    private func migrateIfNeeded() {
        guard let legacy else { return }
        let flag = key(.migrated)
        guard !legacy.defaults.bool(forKey: flag) else { return }
        legacy.defaults.set(true, forKey: flag)
        let statsPrefix = legacy.prefix + "stats.", donePrefix = legacy.prefix + "done."
        var changed = false
        for (k, value) in legacy.defaults.dictionaryRepresentation() {
            if k.hasPrefix(statsPrefix) {
                let game = String(k.dropFirst(statsPrefix.count))
                guard Self.usable(game), let d = value as? Data, let r = try? JSONDecoder().decode(WinLoss.self, from: d) else { continue }
                games[game] = (games[game] ?? WinLoss()) + r
                changed = true
            } else if k.hasPrefix(donePrefix), (value as? Bool) == true || (value as? NSNumber)?.boolValue == true {
                let match = String(k.dropFirst(donePrefix.count))
                guard Self.usable(match) else { continue }
                insertCounted(match)
                changed = true
            }
        }
        if changed { save(games: true, counted: true) }
    }

    private func notify() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.didChange, object: self)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: self) }
        }
    }

    static func usable(_ id: String) -> Bool { !id.isEmpty && id.count <= maxIDLength }

    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Drops the least recently used entries above `max`.
    private static func prune<V>(_ table: inout [String: V], max: Int, by date: (V) -> Date) {
        guard table.count > max else { return }
        for (k, _) in table.sorted(by: { date($0.value) < date($1.value) }).prefix(table.count - max) {
            table.removeValue(forKey: k)
        }
    }
}

private extension RecordBook.Chat {
    mutating func noteRecent(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        recent.removeAll { ids.contains($0) }
        recent.append(contentsOf: ids)
        if recent.count > RecordBook.maxRecent { recent.removeFirst(recent.count - RecordBook.maxRecent) }
    }
}
