import Foundation

/// The LOBBY of a live match (docs/specs/LIVE_PLAY.md §2), before any move: who created it and who has joined.
/// A grow-only set: every device merges `joined ∪ {me}` with every lobby packet it has seen for the match
/// (`MatchStore.mergeLiveLobby`), so all devices that know the same members compute the same seat order:
/// the host first, then by (join time, player id). Travels in the normal signed envelope (`WireMatch.l`).
public struct LiveLobby: Codable, Equatable {
    /// One joined player (wire keys: i = player id, a = `PlayerProfile` wire string, t = join time in epoch ms).
    public struct Member: Codable, Equatable {
        public var i: String
        public var a: String
        public var t: Int
        public init(id: String, profile: String, joinedAt: Int) { i = id; a = profile; t = joinedAt }
        public var id: String { i }
        public var profile: String { a }
        public var joinedAt: Int { t }
    }

    /// What travels inside the packet (`l`).
    struct Wire: Codable, Equatable {
        var h: String          // host player id
        var c: Int             // created, epoch ms
        var j: [Member]        // joined members
        var k: Int?            // 1 = the host cancelled the lobby
    }

    public var gameID: String
    public var rulesVersion: Int
    public var matchID: String
    public var seed: MatchSeed
    public var options: [String: String]
    public var host: String
    public var created: Int
    /// Canonical order (host first, then join time, then id). Always kept sorted.
    public private(set) var members: [Member]
    /// The host cancelled this lobby (sticky once any device has seen it).
    public var cancelled = false

    /// Most members a lobby keeps (bigger than any chat we expect; the start seats only `GameDescriptor.seats`).
    public static let maxMembers = 32

    public init(gameID: String, rulesVersion: Int, matchID: String, seed: MatchSeed, options: [String: String] = [:],
                host: Member, created: Int) {
        self.gameID = gameID; self.rulesVersion = rulesVersion; self.matchID = matchID; self.seed = seed
        self.options = options; self.host = host.id; self.created = created
        members = [host]
    }

    public func contains(_ id: String) -> Bool { members.contains { $0.id == id } }
    public var hostMember: Member? { members.first { $0.id == host } }

    /// The seat order: host first, then by (join time, player id).
    static func canonical(_ list: [Member], host: String) -> [Member] {
        list.sorted { a, b in
            if (a.id == host) != (b.id == host) { return a.id == host }
            if a.t != b.t { return a.t < b.t }
            return a.id < b.id
        }
    }

    /// Adds (or merges) one member. Returns true if anything changed.
    @discardableResult
    public mutating func join(_ m: Member) -> Bool { merge(members: [m]) }

    /// G-Set union with another copy of the SAME lobby (same match, game and host). Returns true if anything changed.
    @discardableResult
    public mutating func merge(_ other: LiveLobby) -> Bool {
        guard other.matchID == matchID, other.gameID == gameID, other.host == host, other.seed == seed else { return false }
        var changed = merge(members: other.members)
        if other.cancelled && !cancelled { cancelled = true; changed = true }
        return changed
    }

    private mutating func merge(members incoming: [Member]) -> Bool {
        var byID: [String: Member] = [:]
        for m in members { byID[m.id] = m }
        var changed = false
        for raw in incoming {
            guard let m = Self.sanitized(raw) else { continue }
            if let old = byID[m.id] {
                // Same player seen twice: keep the earlier join (ties: the smaller profile) — the same on every device.
                if m.t < old.t || (m.t == old.t && m.a < old.a) { byID[m.id] = m; changed = true }
            } else if byID.count < Self.maxMembers {
                byID[m.id] = m
                changed = true
            }
        }
        if changed { members = Self.canonical(Array(byID.values), host: host) }
        return changed
    }

    static func sanitized(_ m: Member) -> Member? {
        guard !m.i.isEmpty, m.i.count <= 64, m.t >= 0, m.t < LiveLimits.maxStartMs else { return nil }
        return Member(id: m.i, profile: PlayerProfile.sanitizedWire(m.a), joinedAt: m.t)
    }

    // MARK: Packets

    /// JSON of a lobby packet: the normal envelope with empty players/moves and the lobby in `l`.
    private struct Packet: Codable {
        var f: Int
        var g: String
        var r: Int
        var i: String
        var s: MatchSeed
        var p: [String]
        var o: [String: String]?
        var m: [Int]
        var h: String
        var b: String?
        var l: Wire
        var c: Int?
    }

    /// The signed message URL of this lobby, sent by `senderID`.
    public func url(senderID: String) throws -> URL {
        let packet = Packet(f: MatchCodec.wireFormat, g: gameID, r: rulesVersion, i: matchID, s: seed, p: [],
                            o: options.isEmpty ? nil : options, m: [], h: "", b: senderID,
                            l: Wire(h: host, c: created, j: members, k: cancelled ? 1 : nil), c: LiveBubbles.capability)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return MatchPacket.makeURL(gameID: gameID, json: try enc.encode(packet))
    }

    /// Decodes + checks a lobby packet (signature, game, rules version, sizes). Throws `MatchError`.
    public static func decode(_ url: URL, descriptor: GameDescriptor) throws -> LiveLobby {
        let packet = try MatchPacket.open(url)
        let p: Packet
        do { p = try JSONDecoder().decode(Packet.self, from: packet.json) } catch { throw MatchError.badPacket("not a lobby") }
        guard p.f <= MatchCodec.wireFormat else { throw MatchError.rulesVersionMismatch(theirs: 999, ours: 0) }
        guard p.g == descriptor.id, descriptor.live != nil else { throw MatchError.badPacket("game mismatch") }
        guard p.r == descriptor.rulesVersion else { throw MatchError.rulesVersionMismatch(theirs: p.r, ours: descriptor.rulesVersion) }
        guard p.i.count <= 64, !p.l.h.isEmpty, p.l.h.count <= 64, p.l.c >= 0, p.l.j.count <= maxMembers * 2,
              p.l.j.contains(where: { $0.i == p.l.h }) else { throw MatchError.badPacket("lobby") }
        guard let host = p.l.j.first(where: { $0.i == p.l.h }).flatMap(sanitized) else { throw MatchError.badPacket("lobby") }
        var lobby = LiveLobby(gameID: p.g, rulesVersion: p.r, matchID: p.i, seed: p.s, options: p.o ?? [:],
                              host: host, created: p.l.c)
        _ = lobby.merge(members: p.l.j)
        lobby.cancelled = p.l.k == 1
        return lobby
    }

    /// Cheap check (signature verified) of what a live packet is, without knowing the game type.
    public enum Kind: Equatable { case lobby(matchID: String), match(matchID: String) }

    public static func kind(of url: URL) -> Kind? {
        guard let packet = try? MatchPacket.open(url),
              let obj = try? JSONSerialization.jsonObject(with: packet.json) as? [String: Any],
              let id = obj["i"] as? String else { return nil }
        if obj["st"] == nil, obj["l"] != nil { return .lobby(matchID: id) }
        return .match(matchID: id)
    }
}

/// Bounds for live timestamps on the wire.
enum LiveLimits {
    /// Biggest gap between two entries we accept (~1 year; also keeps the sums far from overflow).
    static let maxDeltaMs = 366 * 24 * 3600 * 1000
    /// Start / join times must be plausible epoch ms (0 ..< year 5138).
    static let maxStartMs = 100_000_000_000_000
}
