import UIKit

/// What the shared host needs from its container (the Messages extension, or the Lab app).
@MainActor
public protocol MatchTransport: AnyObject {
    /// Stable id of the local player in this conversation (MSConversation.localParticipantIdentifier).
    var localPlayerID: String { get }
    /// Identifies the conversation (one key per chat), used to find unsent turns.
    var conversationKey: String { get }
    /// Identifies the chat for records and the friend cache. Default: `conversationKey`.
    var chatKey: String { get }
    /// This device's ids for the other people in the chat (`remoteParticipantIdentifiers`). Default: [] (unknown).
    var remotePlayerIDs: [String] { get }
    /// Remote id of whoever sent the message being opened (`senderParticipantIdentifier`). Default: nil (me / unknown).
    var openedMessageSenderID: String? { get }
    /// Whether finished matches count toward this device's record and teach the friend cache. Default: true
    /// (the Lab: Player 1 only — both players share one device).
    var countsRecords: Bool { get }
    /// Label for a player in the HUD ("You", "Friend", "Player 2"...).
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String
    /// Title of the hand-over button ("Send", "Pass to Player 2").
    var sendTitle: String { get }
    /// Hand the finished turn to the conversation.
    func deliver(_ turn: OutgoingTurn)
    /// Leave the game screen (collapse / go back to the picker).
    func closeGame()
    /// Start a new match of `gameID` (rematch).
    func startNewMatch(gameID: String)
    /// LIVE games: send `turn` right away (no compose field) — after every local move, lobby join and start.
    /// `completion(false)` = it could only be staged (the user must tap Send). Default: `deliver` + true.
    func deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void)
    /// This device's clock (LIVE turn clocks and entry timestamps). Default: `Date()`. Tests inject skewed clocks.
    var now: Date { get }
    /// The local player's profile (`PlayerProfile` wire string), written into their seat of every turn they send.
    /// Default: `ProfileStore.shared.wireProfile`.
    var localProfileCode: String { get }
    /// LIVE: packets of `match` the container can see right now without `didReceive` (Messages: the conversation's
    /// selected message when it belongs to `match` — Messages may refresh it when the session's bubble updates).
    /// Polled every 2 s while a live lobby / match is on screen, so it must be cheap. Default: none.
    func observedLivePackets(match: String) -> [URL]
}

extension MatchTransport {
    public var localProfileCode: String { ProfileStore.shared.wireProfile }
    public func deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void) {
        deliver(turn)
        completion(true)
    }
    public var now: Date { Date() }
    public func observedLivePackets(match: String) -> [URL] { [] }
}

/// A container screen that can take LIVE packets for the match it shows (Messages `didReceive`).
@MainActor
public protocol LiveReceiving: AnyObject {
    /// The match on screen (lobby or game), nil if none.
    var liveMatchID: String? { get }
    /// A packet for that match arrived from another device while it is open.
    func receiveLive(_ url: URL)
    /// Catch up on anything that may have been missed (re-activation, polling): idempotent, no-op when nothing changed.
    /// Default: nothing.
    func refreshLive()
}

extension LiveReceiving {
    public func refreshLive() {}
}

/// A finished turn, ready to become an iMessage.
public struct OutgoingTurn {
    public let url: URL
    public let gameID: String
    public let matchID: String
    public let moveCount: Int
    public let isFinished: Bool
    public let bubble: BubbleContent
    /// The sender's own live-bubble summary of this packet (also cached in the MatchStore by tag).
    public var summary: LiveBubbleSummary? = nil
    /// LIVE: player id whose turn it is after this packet (nil when finished / a lobby). Lets the Lab pass the phone.
    public var activePlayerID: String? = nil
    /// LIVE: a lobby packet (join / cancel), not a match yet.
    public var isLobby = false
    /// Media the local player made during this turn (e.g. a voice recording), sent to the chat with the game message
    /// (before it). Display-only: never part of the packet, replay or anti-cheat.
    public var attachments: [TurnAttachment] = []
}

/// A file that goes to the chat with a turn (`GameStage.attachToTurn`): Messages sends it as its own message
/// (`MSConversation.sendAttachment`, falling back to `insertAttachment`) before the game message.
public struct TurnAttachment: Equatable {
    /// A local file (e.g. an .m4a in the extension's tmp directory). It must exist until the turn is delivered.
    public let fileURL: URL
    /// The name the chat shows for it ("Sing It Back - Round 2.m4a").
    public let filename: String
    public init(fileURL: URL, filename: String) { self.fileURL = fileURL; self.filename = filename }
}

/// Text + art for the message bubble.
public struct BubbleContent {
    public var image: UIImage?
    public var caption: String
    public var subcaption: String?
    public var trailingCaption: String?
    public var summary: String
    /// `MSMessage.accessibilityLabel` (shared with every viewer: spoiler-free).
    public var accessibilityLabel: String? = nil
}

/// Why a match is read-only on this device.
enum SessionProblem: Equatable {
    case error(MatchError)
    case unreadable(String)
    /// An older bubble of a match we've seen further moves of.
    case stale
}

/// The live match on this device: the verified record, all rebuilt states, and the local player.
/// UI-free; the host view controller drives it.
@MainActor
final class GameSession<R: GameRules> {
    let descriptor: GameDescriptor
    let transport: MatchTransport
    let store: MatchStore

    // Setters are used by this file and GameSession+Live.swift only.
    var record: MatchRecord<R>
    var states: [R.State]
    /// Moves already delivered to the conversation (everything after this is local + unsent).
    var baseCount: Int
    /// First state index the opening replay should animate from.
    var replayFrom: Int
    var problem: SessionProblem?
    var senderLooksModified = false

    var current: R.State { states[states.count - 1] }
    var phase: MatchPhase { R.phase(of: current) }
    var moveCount: Int { record.moves.count }
    var hasUnsentMoves: Bool { record.moves.count > baseCount }
    /// Files to send with the turn being played (`GameStage.attachToTurn`); cleared once it's delivered.
    private(set) var attachments: [TurnAttachment] = []

    /// Registers a file for the turn being played (replaces an earlier one with the same filename). Kept with the
    /// unsent turn (`persistPending`), so a turn Messages restores unsent still carries it.
    func attach(_ a: TurnAttachment) {
        attachments.removeAll { $0.filename == a.filename }
        attachments.append(a)
        if hasUnsentMoves { persistPending() }
    }

    /// The local player's seat: the seat holding our id, or an open seat we're allowed to claim.
    var localSeat: Seat? {
        if let i = record.players.firstIndex(of: transport.localPlayerID) { return i }
        if case .turn(let s) = phase, s < record.players.count, record.players[s].isEmpty { return s }
        return nil
    }

    var isLocalTurn: Bool {
        guard problem == nil, let seat = localSeat, case .turn(let s) = phase else { return false }
        return s == seat
    }

    // MARK: Creation

    init(descriptor: GameDescriptor, transport: MatchTransport, store: MatchStore,
                 record: MatchRecord<R>, states: [R.State], baseCount: Int, replayFrom: Int, problem: SessionProblem?) {
        self.descriptor = descriptor; self.transport = transport; self.store = store
        self.record = record; self.states = states; self.baseCount = baseCount
        self.replayFrom = replayFrom; self.problem = problem
    }

    static func make(_ launch: MatchLaunch, descriptor: GameDescriptor, transport: MatchTransport, store: MatchStore) -> GameSession<R> {
        switch launch {
        case .new(let options, let seed):
            let record = MatchRecord<R>(gameID: descriptor.id, rulesVersion: descriptor.rulesVersion,
                                        matchID: Self.newMatchID(), seed: seed ?? .random(),
                                        players: [transport.localPlayerID] + Array(repeating: "", count: max(0, descriptor.seats - 1)),
                                        options: options, moves: [],
                                        profiles: [transport.localProfileCode] + Array(repeating: "", count: max(0, descriptor.seats - 1)))
            let s = GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                                states: [R.newMatch(record.setup)], baseCount: 0, replayFrom: 0, problem: nil)
            return s

        case .resume(let pending):
            guard let url = URL(string: pending.url) else { return failed(MatchError.badPacket("bad saved turn"), descriptor, transport, store) }
            do {
                let decoded = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor)
                return GameSession(descriptor: descriptor, transport: transport, store: store, record: decoded.record,
                                   states: decoded.states, baseCount: pending.baseCount,
                                   replayFrom: decoded.states.count - 1, problem: nil)
            } catch {
                store.clearPending(match: pending.matchID)
                return failed(error, descriptor, transport, store)
            }

        case .open(let url) where descriptor.live != nil:
            return makeLive(url, descriptor: descriptor, transport: transport, store: store)

        case .open(let url):
            let decoded: (record: MatchRecord<R>, states: [R.State], info: PacketInfo)
            do { decoded = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: descriptor) }
            catch { return failed(error, descriptor, transport, store) }

            let record = decoded.record
            let n = record.moves.count
            let local = transport.localPlayerID
            // Our unsent turn vs. this record: may advance `known` over our own verified moves, or catch a forgery.
            if Self.pendingContradicts(record, local: local, descriptor: descriptor, store: store) {
                return GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                                   states: decoded.states, baseCount: n, replayFrom: n, problem: .error(.forgedSeat))
            }
            let known = store.knownMoveCount(match: record.matchID)

            // Someone else's message must never contain new moves for OUR seat. The packet's sender id is forgeable,
            // so Messages' own sender (a remote participant) also counts as "someone else", whatever the packet says.
            let fromSomeoneElse = decoded.info.senderID != local || transport.openedMessageSenderID != nil
            if let mySeat = record.players.firstIndex(of: local), fromSomeoneElse, known > 0, known < n {
                if record.moves[known..<n].contains(where: { $0.s == mySeat }) {
                    return GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                                       states: decoded.states, baseCount: n, replayFrom: n, problem: .error(.forgedSeat))
                }
            }

            // An unsent local turn that started from exactly this message wins (no redo by reopening).
            if let p = store.pending(match: record.matchID) {
                if p.baseCount == n, let pu = URL(string: p.url),
                   let mine = try? MatchCodec.decode(try MatchPacket.open(pu), as: R.self, descriptor: descriptor),
                   mine.record.moves.count >= n,
                   mine.record.moves.prefix(n).map({ R.wireCompacted($0.m) }) == record.moves.map({ R.wireCompacted($0.m) }) {
                    store.noteSeen(match: record.matchID, moveCount: n)
                    Self.noteVerifiedOpen(url, decoded, local: local, store: store, watched: n)
                    let restored = GameSession(descriptor: descriptor, transport: transport, store: store, record: mine.record,
                                               states: mine.states, baseCount: n, replayFrom: mine.states.count - 1, problem: nil)
                    // The unsent turn's media (e.g. a voice recording) comes back with it; gone files are skipped.
                    restored.attachments = (p.attachments ?? []).compactMap { pair in
                        guard pair.count == 2 else { return nil }
                        return TurnAttachment(fileURL: URL(fileURLWithPath: pair[0]), filename: pair[1])
                    }
                    return restored
                } else if p.baseCount < n {
                    store.clearPending(match: record.matchID)
                }
            }

            if n < known {
                return GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                                   states: decoded.states, baseCount: n, replayFrom: n, problem: .stale)
            }

            store.noteSeen(match: record.matchID, moveCount: n)
            // Replay what we haven't watched yet (capped so long turns don't drag on).
            let from = Self.replayStart(record, store: store, known: known, local: local)
            let s = GameSession(descriptor: descriptor, transport: transport, store: store, record: record,
                                states: decoded.states, baseCount: n, replayFrom: from, problem: nil)
            Self.noteVerifiedOpen(url, decoded, local: local, store: store)
            s.senderLooksModified = decoded.info.senderIntegrityFlags != 0 && decoded.info.senderID != local
            s.noteFriends(packetSender: decoded.info.senderID)
            // A friend's final move counts toward records once it has been watched (`noteWatchedAll`), not here:
            // the drawer / Records header would reveal the winner before the opening replay.
            return s
        }
    }

    static func failed(_ error: Error, _ d: GameDescriptor, _ t: MatchTransport, _ st: MatchStore) -> GameSession<R> {
        let rec = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "invalid", seed: MatchSeed(1),
                                 players: Array(repeating: "", count: d.seats), options: [:], moves: [])
        let problem: SessionProblem = (error as? MatchError).map { .error($0) } ?? .unreadable("\(error)")
        return GameSession(descriptor: d, transport: t, store: st, record: rec,
                           states: [R.newMatch(rec.setup)], baseCount: 0, replayFrom: 0, problem: problem)
    }

    static func newMatchID() -> String { MatchIDs.make() }

    // MARK: Playing

    /// Applies a local move. Returns the before/after states, or nil if the move isn't allowed now.
    func submit(_ move: R.Move) -> (before: R.State, after: R.State, seat: Seat)? {
        if descriptor.live != nil { return submitLive(move)?.steps.last.map { ($0.before, $0.after, $0.seat) } }
        guard isLocalTurn, let seat = localSeat else { return nil }
        let before = current
        guard R.validate(move, by: seat, in: before) == .ok else { return nil }
        if record.players[seat].isEmpty { record.players[seat] = transport.localPlayerID }
        stampLocalProfile(seat)
        let after = R.apply(move, by: seat, to: before)
        record.moves.append(SeatedMove(seat: seat, move: move))
        states.append(after)
        persistPending()
        return (before, after, seat)
    }

    /// Saved after EVERY local move, before it animates.
    func persistPending() {
        guard let url = try? MatchCodec.encode(record, finalState: current, senderID: transport.localPlayerID, compactBefore: baseCount) else { return }
        store.savePending(.init(matchID: record.matchID, gameID: descriptor.id, conversation: transport.conversationKey,
                                baseCount: baseCount, url: url.absoluteString, savedAt: Date(),
                                attachments: attachments.isEmpty ? nil : attachments.map { [$0.fileURL.path, $0.filename] }))
    }

    /// Writes the local player's current profile into their seat (display-only; other seats keep what arrived).
    func stampLocalProfile(_ seat: Seat) {
        guard seat >= 0, seat < record.players.count else { return }
        if record.profiles.count != record.players.count {
            record.profiles = MatchRecord<R>.sanitizedProfiles(record.profiles, seats: record.players.count)
        }
        record.profiles[seat] = PlayerProfile.sanitizedWire(transport.localProfileCode)
    }

    /// Profile string to DISPLAY for a seat: the local player's live profile for their own seat (a friend's
    /// packet can't restyle us), otherwise whatever that seat's owner last sent ("" = unknown).
    func profile(for seat: Seat) -> String {
        if seat == localSeat { return PlayerProfile.sanitizedWire(transport.localProfileCode) }
        return record.profile(of: seat)
    }

    func outgoingTurn(names: [String], iconDrawer: @escaping (CGContext, CGRect) -> Void) -> OutgoingTurn? {
        if hasUnsentMoves, let seat = localSeat { stampLocalProfile(seat) }
        // Live chains go to devices that may have missed earlier packets: never compact them.
        let compact = descriptor.live == nil ? baseCount : 0
        guard let url = try? MatchCodec.encode(record, finalState: current, senderID: transport.localPlayerID, compactBefore: compact) else { return nil }
        // Spoiler-free: every viewer (and notifications) sees this; each phone's live bubble shows its own result.
        let bubble = BubbleRenderer.alternate(descriptor: descriptor, finished: phase.isFinished,
                                              senderName: PlayerProfile(wire: transport.localProfileCode).name,
                                              iconDrawer: iconDrawer)
        var turn = OutgoingTurn(url: url, gameID: descriptor.id, matchID: record.matchID, moveCount: record.moves.count,
                                isFinished: phase.isFinished, bubble: bubble)
        turn.summary = cacheOwnSummary(url)
        if hasUnsentMoves { turn.attachments = attachments.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) } }
        if descriptor.live != nil, let s = phase.activeSeat, s < record.players.count { turn.activePlayerID = record.players[s] }
        return turn
    }

    /// Call once the turn has been handed to the conversation.
    /// The pending turn stays saved until the container confirms the message really went out
    /// (`MatchStore.confirmSent`), so deleting it from the compose field doesn't lose (or re-roll) the turn.
    func markDelivered() {
        // These moves were seen live on this phone: opening my own bubble never replays them (replay-bug.md).
        store.noteSeen(match: record.matchID, moveCount: record.moves.count)
        store.noteWatched(match: record.matchID, moveCount: record.moves.count)
        baseCount = record.moves.count
        attachments = []
        if case .finished(let result) = phase {
            countFinish(result)
        }
    }

    func botMove() -> R.Move? {
        guard let seat = localSeat, isLocalTurn else { return nil }
        var rng = SeededRandom(seed: record.seed, stream: 0xB07_0000 &+ UInt64(record.moves.count))
        return R.botMove(for: seat, in: current, rng: &rng)
    }
}

/// Fresh random match ids (not part of any rules: ids only name a match).
enum MatchIDs {
    static func make() -> String {
        let a = UInt64.random(in: 0...UInt64.max), b = UInt32.random(in: 0...UInt32.max)
        return String(a, radix: 36) + String(b, radix: 36)
    }
}
