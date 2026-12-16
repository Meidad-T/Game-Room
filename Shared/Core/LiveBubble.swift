import Foundation

// Live message bubbles (FLOW lane): what each phone shows in the chat transcript for a game message, computed
// on THAT phone. A summary is built only from data this device verified (full replay of the packet) or produced
// itself (the sender's own turn). Display-only: never used by rules, replay, fingerprint or anti-cheat.

/// The verified facts a live bubble needs about one message (one packet URL).
public struct LiveBubbleSummary: Codable, Equatable {
    public var gameID: String
    public var matchID: String
    /// The packet's signature tag (`t` in the URL): unique per message, the cache key.
    public var tag: String
    public var moveCount: Int
    /// Participant id per seat ("" = open seat).
    public var players: [String]
    /// Display-only profile per seat (`PlayerProfile` wire string, "" = unknown).
    public var profiles: [String]
    /// Who produced the packet (self-declared `b`).
    public var senderID: String?
    /// The sender app's client capability (`c`, 0 = an older app). See `LiveBubbles.capability`.
    public var senderCapability: Int
    /// Seat of the last move in the log.
    public var lastMover: Seat?
    /// Index of the last move made by each seat (-1 = none). The bubble applies the forged-seat rule with it.
    public var lastMoveIndex: [Int]
    /// Whose turn it is (nil when finished).
    public var activeSeat: Seat?
    public var result: MatchResult?
    /// Big score text per seat (`Scoreboard.Line.score`).
    public var scores: [String]
    public var status: String?

    public var isFinished: Bool { result != nil }

    public init(gameID: String, matchID: String, tag: String, moveCount: Int, players: [String], profiles: [String],
                senderID: String?, senderCapability: Int = 0, lastMover: Seat?, lastMoveIndex: [Int] = [],
                activeSeat: Seat?, result: MatchResult?, scores: [String], status: String?) {
        self.gameID = gameID; self.matchID = matchID; self.tag = tag; self.moveCount = moveCount
        self.players = players; self.profiles = profiles; self.senderID = senderID; self.senderCapability = senderCapability
        self.lastMover = lastMover; self.lastMoveIndex = lastMoveIndex; self.activeSeat = activeSeat; self.result = result
        self.scores = scores; self.status = status
    }

    /// Profile wire string of `seat` ("" if unknown).
    public func profile(of seat: Seat?) -> String {
        guard let seat, seat >= 0, seat < profiles.count else { return "" }
        return profiles[seat]
    }
}

extension LiveBubbleSummary {
    /// Summary of a verified (or locally produced) record and its final state.
    init<R: GameRules>(record: MatchRecord<R>, final: R.State, senderID: String?, senderCapability: Int, tag: String) {
        let phase = R.phase(of: final)
        let board = R.scoreboard(of: final)
        let seats = record.players.count
        var last = Array(repeating: -1, count: seats)
        for (i, m) in record.moves.enumerated() where m.s >= 0 && m.s < seats { last[m.s] = i }
        self.init(gameID: record.gameID, matchID: record.matchID, tag: tag, moveCount: record.moves.count,
                  players: record.players, profiles: MatchRecord<R>.sanitizedProfiles(record.profiles, seats: seats),
                  senderID: senderID, senderCapability: senderCapability, lastMover: record.moves.last?.s,
                  lastMoveIndex: last, activeSeat: phase.activeSeat, result: phase.result,
                  scores: (0..<seats).map { $0 < board.lines.count ? board.lines[$0].score : "" }, status: board.status)
    }

    /// Fully verifies `url` (signature, replay of every move, fingerprint: `MatchCodec.decode`) and summarizes it.
    /// Pure and safe off the main thread (that's where transcript bubbles call it).
    static func verified<R: GameRules>(_ rules: R.Type, url: URL, descriptor: GameDescriptor) throws -> LiveBubbleSummary {
        guard let tag = MatchPacket.tag(in: url) else { throw MatchError.badPacket("missing fields") }
        let d = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor)
        return LiveBubbleSummary(record: d.record, final: d.states[d.states.count - 1], senderID: d.info.senderID,
                                 senderCapability: d.info.senderCapability, tag: tag)
    }
}

/// Why a live bubble can't show a verified summary.
public enum LiveBubbleProblem: Equatable {
    /// The game isn't in this build.
    case unknownGame
    /// Different rules version / newer wire format.
    case needsUpdate
    /// Tampered, unreadable, or contains moves for my seat that I didn't make. The expanded view explains.
    case unverifiable

    /// Maps a decode error to a bubble problem.
    public init(_ error: Error) {
        switch error as? MatchError {
        case .unknownGame?: self = .unknownGame
        case .rulesVersionMismatch?: self = .needsUpdate
        default: self = .unverifiable
        }
    }
}

/// What a live bubble shows on THIS phone (bubble-plan.md §4). The first matching rule of `resolve` wins.
public enum LiveBubbleState: Equatable {
    /// Decoding in the background (icon + game name only).
    case loading
    case problem(LiveBubbleProblem)
    /// A friend's turn I haven't watched yet (no score, no status).
    case unwatched
    /// A friend's FIRST move to an open seat I can take, not watched yet.
    case challenge
    /// A finished match I haven't watched yet ("Tap to see who won").
    case unwatchedFinished
    /// An older message of a match this phone has seen further moves of.
    case earlier
    case yourTurn
    /// My move is in; the friend is up.
    case waiting
    /// Not my match (no seat): someone else is up.
    case spectating
    case won
    case lost
    case draw
    /// Not my match: someone won.
    case finishedSpectator

    /// Score rows may be drawn.
    public var showsScore: Bool {
        switch self {
        case .yourTurn, .waiting, .spectating, .won, .lost, .draw, .finishedSpectator: return true
        default: return false
        }
    }

    /// The winner (or a draw) may be shown.
    public var revealsResult: Bool {
        switch self {
        case .won, .lost, .draw, .finishedSpectator: return true
        default: return false
        }
    }

    /// Every state once (Lab gallery, tests).
    public static let gallery: [LiveBubbleState] = [
        .unwatched, .challenge, .unwatchedFinished, .yourTurn, .waiting, .won, .lost, .draw,
        .spectating, .finishedSpectator, .earlier, .loading, .problem(.needsUpdate), .problem(.unverifiable),
    ]

    /// The local player's seat in a summary: the seat holding my id, or (for someone else's message) the open seat
    /// whose turn it is — the same rule as `GameSession.localSeat`.
    public static func localSeat(_ s: LiveBubbleSummary, localPlayerID: String, sentByMe: Bool) -> Seat? {
        if let i = s.players.firstIndex(of: localPlayerID) { return i }
        if !sentByMe, let a = s.activeSeat, a >= 0, a < s.players.count, s.players[a].isEmpty { return a }
        return nil
    }

    /// PURE decision table. `watchedCount` = moves this phone has watched (`MatchStore.watchedMoveCount`),
    /// `knownCount` = newest move count seen (`MatchStore.knownMoveCount`). `sentByMe`: my own message (sent or
    /// staged) — I watched it live.
    public static func resolve(_ s: LiveBubbleSummary?, problem: LiveBubbleProblem?, localPlayerID: String,
                               watchedCount: Int, knownCount: Int, sentByMe: Bool) -> LiveBubbleState {
        if let problem { return .problem(problem) }
        guard let s else { return .loading }
        let n = s.moveCount
        let me = localSeat(s, localPlayerID: localPlayerID, sentByMe: sentByMe)
        // Same rule as GameSession: someone else's message must never contain new moves for MY seat.
        if !sentByMe, s.senderID != localPlayerID, let mine = s.players.firstIndex(of: localPlayerID),
           knownCount > 0, knownCount < n, mine < s.lastMoveIndex.count, s.lastMoveIndex[mine] >= knownCount {
            return .problem(.unverifiable)
        }
        if max(knownCount, watchedCount) > n { return .earlier }
        let watched = sentByMe || watchedCount >= n
        if !watched {
            if s.isFinished { return .unwatchedFinished }
            if let me, me < s.players.count, s.players[me].isEmpty { return .challenge }
            return .unwatched
        }
        if let result = s.result {
            switch result {
            case .draw: return .draw
            case .win(let w):
                guard let me else { return .finishedSpectator }
                return w == me ? .won : .lost
            }
        }
        guard let me else { return .spectating }
        return s.activeSeat == me ? .yourTurn : .waiting
    }
}

/// Live-bubble switches: the sender's capability on the wire, and when a turn may be sent with a live layout.
public enum LiveBubbles {
    /// This build's client capability, written into every packet (`c`): 1 = renders live (transcript) bubbles.
    public static let capability = 1

    /// The user's setting key in `SharedDefaults.store` (the home-screen app's Settings switch).
    public static let settingKey = "gr.liveBubbles"

    /// Whether a turn goes out as a live bubble: the build flag, the user's switch, a 1:1 chat, and the OTHER player's
    /// app must render live bubbles (learned from a packet they sent in this match). Otherwise the spoiler-free
    /// template alone, so the first message of every match is a template and replies upgrade. Group chats always get
    /// the template: every member receives the bubble, and only the other player's app version is known (an older
    /// build would expand itself from a live bubble).
    public static func usesLiveLayout(peerCapability: Int, remoteCount: Int, enabled: Bool,
                                      buildFlag: Bool = AppConfig.liveBubbles) -> Bool {
        buildFlag && enabled && remoteCount == 1 && peerCapability >= 1
    }
}

// MARK: - Packet peeks (no replay)

extension MatchPacket {
    /// The signature tag `t` of a packet URL (unverified; a per-message cache key).
    public static func tag(in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value
    }

    /// Signature-checked facts about a packet without replaying it: match id, move count, sender id (`b`) and the
    /// sender's client capability (`c`, 0 when absent).
    public static func peekDetails(_ url: URL) -> (gameID: String, matchID: String, moveCount: Int, senderID: String?, capability: Int)? {
        guard let packet = try? open(url),
              let obj = try? JSONSerialization.jsonObject(with: packet.json) as? [String: Any],
              let id = obj["i"] as? String, let moves = obj["m"] as? [Any] else { return nil }
        return (packet.gameID, id, moves.count, obj["b"] as? String, (obj["c"] as? Int) ?? 0)
    }
}
