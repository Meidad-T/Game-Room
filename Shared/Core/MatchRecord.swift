import Foundation
import Compression
import CryptoKit

/// One move in the match log, tagged with the seat that made it.
public struct SeatedMove<Move: Codable & Equatable>: Codable, Equatable {
    public var s: Seat
    public var m: Move
    public init(seat: Seat, move: Move) { s = seat; m = move }
    public var seat: Seat { s }
    public var move: Move { m }
}

/// The full, replayable history of a match. This (and only this) travels inside the iMessage.
/// The current state is never sent — every phone rebuilds it from the seed + moves.
public struct MatchRecord<R: GameRules>: Equatable {
    public var gameID: String
    public var rulesVersion: Int
    public var matchID: String
    public var seed: MatchSeed
    /// Participant id per seat ("" = seat not claimed yet).
    public var players: [String]
    public var options: [String: String]
    public var moves: [SeatedMove<R.Move>]
    /// Display-only profile per seat (`PlayerProfile` wire string: avatar code + optional name, "" = unknown).
    /// Each player stamps their own seat when they send; never used by rules, replay or verification.
    public var profiles: [String] = []
    /// LIVE games: claimed time of every entry (epoch ms from the device that made it), parallel to `moves`,
    /// non-decreasing, never before `startTime` (wire `t`, sent as deltas). Classic games: empty.
    public var times: [Int] = []
    /// LIVE games: when the host started the match (epoch ms, wire `st`). nil for classic games.
    public var startTime: Int? = nil

    public var setup: MatchSetup { MatchSetup(seed: seed, seats: players.count, options: options) }

    /// The profile string of `seat` ("" if unknown).
    public func profile(of seat: Seat) -> String { seat >= 0 && seat < profiles.count ? profiles[seat] : "" }

    /// Sanitized per-seat profiles sized to `seats` (malformed / oversized entries become "").
    static func sanitizedProfiles(_ raw: [String]?, seats: Int) -> [String] {
        (0..<max(0, seats)).map { i in
            guard let raw, i < raw.count else { return "" }
            return PlayerProfile.sanitizedWire(raw[i])
        }
    }
}

/// Why a received message could not be opened.
public enum MatchError: Error, Equatable, CustomStringConvertible {
    case badPacket(String)
    case badSignature
    case unknownGame(String)
    case rulesVersionMismatch(theirs: Int, ours: Int)
    case outOfTurn(index: Int)
    case illegalMove(index: Int, reason: String)
    case fingerprintMismatch
    case forgedSeat

    public var description: String {
        switch self {
        case .badPacket(let why): return "Damaged message (\(why))."
        case .badSignature: return "This move was changed after it was sent."
        case .unknownGame(let id): return "Unknown game \"\(id)\". Update Game Room to play it."
        case .rulesVersionMismatch(let theirs, let ours):
            return theirs > ours ? "Your friend has a newer Game Room. Update the app to keep playing."
                                 : "Your friend needs to update Game Room to keep playing."
        case .outOfTurn(let i): return "Move \(i + 1) was played out of turn."
        case .illegalMove(let i, let reason): return "Move \(i + 1) isn't allowed: \(reason)"
        case .fingerprintMismatch: return "The results in this message don't match the moves. It may come from a modified app."
        case .forgedSeat: return "This message contains moves for you that you didn't make."
        }
    }

    /// True for errors that mean someone tampered with the match (shown with a warning style).
    public var isTamper: Bool {
        switch self {
        case .badSignature, .outOfTurn, .illegalMove, .fingerprintMismatch, .forgedSeat: return true
        default: return false
        }
    }
}

/// Re-runs matches move by move. This is the anti-cheat heart of Game Room: a friend's phone can
/// only send INPUTS; the outcome of every input is recomputed here by our own rules.
public enum MatchEngine {
    /// Rebuilds all states (`states[0]` = initial, `states[i]` = after move i).
    /// Throws if any move is out of turn or illegal.
    /// `live`: the game's live config — then every entry needs a timestamp and TIMEOUT entries are checked from the
    /// claimed timestamps (docs/specs/LIVE_PLAY.md §3): `ts >= previous ts + turnSeconds`, claimant a seat != idle seat.
    public static func replay<R: GameRules>(_ record: MatchRecord<R>, live: LivePlay? = nil) throws -> [R.State] {
        var states: [R.State] = [R.newMatch(record.setup)]
        states.reserveCapacity(record.moves.count + 1)
        if live != nil {
            guard let st = record.startTime, record.times.count == record.moves.count else { throw MatchError.badPacket("times") }
            var prev = st
            for t in record.times { guard t >= prev else { throw MatchError.badPacket("times") }; prev = t }
        }
        for (i, entry) in record.moves.enumerated() {
            let state = states[states.count - 1]
            guard case .turn(let seat) = R.phase(of: state), seat == entry.s else { throw MatchError.outOfTurn(index: i) }
            if let live, R.isTimeout(entry.m) {
                if let why = LiveChain<R>.timeoutProblem(record, index: i, live: live) {
                    throw MatchError.illegalMove(index: i, reason: why)
                }
            }
            if case .illegal(let why) = R.validate(entry.m, by: entry.s, in: state) {
                throw MatchError.illegalMove(index: i, reason: why)
            }
            states.append(R.apply(entry.m, by: entry.s, to: state))
        }
        return states
    }

    /// Short hash of a state's fingerprint (sent with every packet, re-checked by the receiver).
    public static func fingerprintHash<R: GameRules>(_ rules: R.Type, _ state: R.State) -> String {
        let digest = SHA256.hash(data: Data(R.fingerprint(of: state).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Wire format

/// JSON layout inside the message (short keys keep URLs small).
struct WireMatch<Move: Codable & Equatable>: Codable {
    var f: Int                    // wire format version
    var g: String                 // game id
    var r: Int                    // rules version
    var i: String                 // match id
    var s: MatchSeed              // seed
    var p: [String]               // players by seat
    var o: [String: String]?      // options
    var m: [SeatedMove<Move>]     // moves
    var h: String                 // fingerprint hash of the final state
    var b: String?                // participant id of whoever produced this packet
    var x: Int?                   // sender device integrity flags (see DeviceIntegrity)
    var a: [String]?              // display-only profile per seat (avatar code + name; "" = unknown). Optional:
                                  // older packets have none, older apps ignore it.
    var c: Int?                   // display-only sender client capability (LiveBubbles.capability; nil = older app).
                                  // Never part of replay or the fingerprint; older apps ignore it.
    var t: [Int]? = nil           // LIVE: entry time deltas in ms (first from `st`), parallel to `m`. nil = classic.
    var st: Int? = nil            // LIVE: start time, epoch ms. nil = classic (or a lobby packet).
    var l: LiveLobby.Wire? = nil  // LIVE: the lobby (before the start; `p` and `m` are empty then).
}

/// What a decoded packet tells us besides the moves.
public struct PacketInfo {
    public var senderID: String?
    public var senderIntegrityFlags: Int
    /// The sender app's client capability (`c`, 0 = an older app). Display-only (live bubbles).
    public var senderCapability: Int = 0
}

public enum MatchCodec {
    public static let wireFormat = 1

    static func encode<R: GameRules>(_ record: MatchRecord<R>, finalState: R.State, senderID: String,
                                     compactBefore: Int = 0) throws -> URL {
        // Moves from earlier messages travel without heavy outcome-free data (GameRules.wireCompacted).
        var moves = record.moves
        for i in 0..<min(compactBefore, moves.count) { moves[i].m = R.wireCompacted(moves[i].m) }
        let wire = WireMatch<R.Move>(
            f: wireFormat, g: record.gameID, r: record.rulesVersion, i: record.matchID, s: record.seed,
            p: record.players, o: record.options.isEmpty ? nil : record.options, m: moves,
            h: MatchEngine.fingerprintHash(R.self, finalState), b: senderID,
            x: DeviceIntegrity.flags == 0 ? nil : DeviceIntegrity.flags,
            a: record.profiles.contains(where: { !$0.isEmpty })
                ? MatchRecord<R>.sanitizedProfiles(record.profiles, seats: record.players.count) : nil,
            c: LiveBubbles.capability,
            t: record.startTime == nil ? nil : LiveChain<R>.deltas(record.times, start: record.startTime ?? 0),
            st: record.startTime)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let json = try enc.encode(wire)
        return MatchPacket.makeURL(gameID: record.gameID, json: json)
    }

    /// Decodes + fully verifies a packet for game `R`. Returns the record and every rebuilt state.
    static func decode<R: GameRules>(_ packet: MatchPacket, as rules: R.Type, descriptor: GameDescriptor) throws
        -> (record: MatchRecord<R>, states: [R.State], info: PacketInfo) {
        let wire: WireMatch<R.Move>
        do { wire = try JSONDecoder().decode(WireMatch<R.Move>.self, from: packet.json) }
        catch { throw MatchError.badPacket("unreadable moves") }
        guard wire.f <= wireFormat else { throw MatchError.rulesVersionMismatch(theirs: 999, ours: 0) }
        guard wire.g == descriptor.id else { throw MatchError.badPacket("game mismatch") }
        guard wire.r == descriptor.rulesVersion else {
            throw MatchError.rulesVersionMismatch(theirs: wire.r, ours: descriptor.rulesVersion)
        }
        var times: [Int] = [], start: Int? = nil
        if descriptor.live != nil {
            // Live: a lobby isn't a match yet; a started match has `minSeats...seats` distinct players + entry times.
            guard wire.st != nil else { throw MatchError.badPacket(wire.l != nil ? "lobby" : "start time") }
            guard descriptor.seatRange.contains(wire.p.count) else { throw MatchError.badPacket("seat count") }
            guard wire.p.allSatisfy({ !$0.isEmpty }), Set(wire.p).count == wire.p.count else { throw MatchError.badPacket("players") }
            guard let st = wire.st, let t = wire.t, let abs = LiveChain<R>.absolute(t, start: st), abs.count == wire.m.count else {
                throw MatchError.badPacket("times")
            }
            times = abs; start = st
        } else {
            guard wire.p.count == descriptor.seats else { throw MatchError.badPacket("seat count") }
        }
        guard wire.i.count <= 64, wire.p.allSatisfy({ $0.count <= 64 }) else { throw MatchError.badPacket("ids") }
        let record = MatchRecord<R>(gameID: wire.g, rulesVersion: wire.r, matchID: wire.i, seed: wire.s,
                                    players: wire.p, options: wire.o ?? [:], moves: wire.m,
                                    profiles: MatchRecord<R>.sanitizedProfiles(wire.a, seats: wire.p.count),
                                    times: times, startTime: start)
        let states = try MatchEngine.replay(record, live: descriptor.live)
        guard MatchEngine.fingerprintHash(R.self, states[states.count - 1]) == wire.h else {
            throw MatchError.fingerprintMismatch
        }
        return (record, states, PacketInfo(senderID: wire.b, senderIntegrityFlags: wire.x ?? 0, senderCapability: wire.c ?? 0))
    }
}

/// The signed, compressed envelope carried in `MSMessage.url`:
/// `https://<host>/play?g=<game>&v=1&d=<base64url(zlib(json))>&t=<hmac>`
public struct MatchPacket {
    public let gameID: String
    public let json: Data

    /// Base URL used for message links. If someone opens it outside iMessage (e.g. on a Mac without
    /// the app) it lands on this page. Change in one place when the website exists.
    public static var baseURL = AppConfig.messageLinkBase

    /// Hard cap for decompressed payloads (protects against zip bombs).
    static let maxJSONBytes = 512 * 1024

    public static func makeURL(gameID: String, json: Data) -> URL {
        let d = Base64URL.encode(Zlib.compress(json))
        var c = URLComponents(string: baseURL)!
        c.queryItems = [
            URLQueryItem(name: "g", value: gameID),
            URLQueryItem(name: "v", value: String(MatchCodec.wireFormat)),
            URLQueryItem(name: "d", value: d),
            URLQueryItem(name: "t", value: PacketSigner.sign(gameID: gameID, payload: d)),
        ]
        return c.url!
    }

    /// Peeks at the game id without verifying anything (used to pick the right game type).
    public static func gameID(in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "g" })?.value
    }

    /// Verified match id + move count of a packet URL, without knowing the game type.
    public static func peek(_ url: URL) -> (gameID: String, matchID: String, moveCount: Int)? {
        guard let packet = try? open(url),
              let obj = try? JSONSerialization.jsonObject(with: packet.json) as? [String: Any],
              let id = obj["i"] as? String, let moves = obj["m"] as? [Any] else { return nil }
        return (packet.gameID, id, moves.count)
    }

    /// Verifies the signature and decompresses. Throws `MatchError`.
    public static func open(_ url: URL) throws -> MatchPacket {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw MatchError.badPacket("no data")
        }
        func value(_ n: String) -> String? { items.first(where: { $0.name == n })?.value }
        guard let g = value("g"), let d = value("d"), let t = value("t") else { throw MatchError.badPacket("missing fields") }
        guard PacketSigner.verify(gameID: g, payload: d, tag: t) else { throw MatchError.badSignature }
        guard let compressed = Base64URL.decode(d), let json = Zlib.decompress(compressed, limit: maxJSONBytes) else {
            throw MatchError.badPacket("corrupt")
        }
        return MatchPacket(gameID: g, json: json)
    }
}

// MARK: - Helpers

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}

enum Zlib {
    static func compress(_ data: Data) -> Data {
        let capacity = data.count + 1024
        var out = Data(count: capacity)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        precondition(n > 0, "zlib compression failed")
        out.count = n
        return out
    }

    static func decompress(_ data: Data, limit: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        var out = Data(count: limit)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, limit,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0, n < limit else { return nil }
        out.count = n
        return out
    }
}
