import Foundation

/// A headless "device" that plays one seat of a LIVE game (Lab demos: `-labLobby N`, `-labLive bots`).
/// It has its own MatchStore, joins lobbies, integrates every packet it receives exactly like a phone, and acts
/// with a human-ish delay: plays its turn, or claims a timeout once one is due. Never used by the extension.
@MainActor
public protocol LiveBotDriver: AnyObject {
    var playerID: String { get }
    /// Seconds the bot waits before acting (default 0.8...1.8).
    var thinkTime: ClosedRange<Double> { get set }
    /// An idle bot never acts on its own (to watch timeouts, claims and removal).
    var isIdle: Bool { get set }
    /// A lobby or match packet from another device.
    func receive(_ url: URL)
    /// Joins the lobby of `url` (a lobby packet): the merged lobby packet to send, nil if it can't.
    func join(_ url: URL) -> OutgoingTurn?
    /// Acts if it's due at `now` (its move, or a claim): the packet to send, nil otherwise.
    func step(now: Date) -> OutgoingTurn?
    /// The match on this bot is over (or it never started / it spectates).
    var isDone: Bool { get }
}

@MainActor
final class LiveBotDevice<P: GamePlugin>: LiveBotDriver {
    let playerID: String
    var thinkTime: ClosedRange<Double> = 0.8...1.8
    var isIdle = false
    private let transport: BotTransport
    private let store: MatchStore
    private var session: GameSession<P.Rules>?
    private var actAt: Date?
    private var rng: SeededRandom

    init(playerID: String, profile: String, store: MatchStore) {
        self.playerID = playerID
        self.store = store
        transport = BotTransport(id: playerID, profile: profile)
        rng = SeededRandom(seed: MatchSeed(UInt64(truncatingIfNeeded: playerID.hashValue)), stream: 0xB0_7B07)
    }

    var isDone: Bool {
        guard let s = session else { return false }
        return s.problem != nil || s.phase.isFinished || s.localSeat == nil
    }

    func receive(_ url: URL) {
        switch LiveLobby.kind(of: url) {
        case .lobby:
            _ = LiveLobbyFlow.receive(url, descriptor: P.descriptor, store: store)
        case .match:
            if let s = session { if s.integrate(url) != .ignored { actAt = nil } }
            else { session = GameSession<P.Rules>.make(.open(url), descriptor: P.descriptor, transport: transport, store: store) }
        case nil:
            break
        }
    }

    func join(_ url: URL) -> OutgoingTurn? {
        guard let incoming = LiveLobbyFlow.receive(url, descriptor: P.descriptor, store: store), !incoming.cancelled else { return nil }
        let lobby = LiveLobbyFlow.join(incoming, transport: transport, store: store)
        return LiveLobbyFlow.turn(lobby, descriptor: P.descriptor, transport: transport, iconDrawer: { _, _ in })
    }

    func step(now: Date) -> OutgoingTurn? {
        guard let s = session, !isDone, !isIdle else { return nil }
        transport.clock = now
        let claim = s.isLocalTurn ? nil : s.canClaim()
        guard s.isLocalTurn || claim != nil else { actAt = nil; return nil }
        if actAt == nil {
            let span = thinkTime.upperBound - thinkTime.lowerBound
            actAt = now.addingTimeInterval(thinkTime.lowerBound + span * Double(rng.next() % 1000) / 1000)
        }
        guard let at = actAt, now >= at else { return nil }
        actAt = nil
        if claim?.endsMatch == true {
            guard s.submitClaim() != nil else { return nil }
        } else {
            guard let move = s.liveBotMove(), s.submitLive(move) != nil else { return nil }
        }
        guard let turn = s.outgoingTurn(names: [], iconDrawer: { P.drawIcon(in: $0, rect: $1) }) else { return nil }
        s.markDelivered()
        return turn
    }
}

/// The transport of a headless bot device: its own id/profile/clock, nothing to show, never counts records.
@MainActor
final class BotTransport: MatchTransport {
    let id: String
    let profile: String
    var clock: Date?
    init(id: String, profile: String) { self.id = id; self.profile = profile }
    var localPlayerID: String { id }
    var conversationKey: String { "live-bot" }
    var countsRecords: Bool { false }
    var sendTitle: String { "Send" }
    var localProfileCode: String { profile }
    var now: Date { clock ?? Date() }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { "Player \(seat + 1)" }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
