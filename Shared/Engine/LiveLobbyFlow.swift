import UIKit

/// The lobby half of LIVE group play (docs/specs/LIVE_PLAY.md §2), game-agnostic: create, join, merge incoming
/// lobby packets (G-Set union in the MatchStore) and turn a lobby into an outgoing packet. The START packet needs
/// the game's rules (fingerprint of the first state): `AnyGame.liveStart`.
@MainActor
enum LiveLobbyFlow {
    static func nowMs(_ transport: MatchTransport) -> Int { Int((transport.now.timeIntervalSince1970 * 1000).rounded(.down)) }

    /// A new lobby hosted by the local player (fresh match id + seed), saved in the store.
    static func create(_ descriptor: GameDescriptor, transport: MatchTransport, store: MatchStore,
                       options: [String: String] = [:], seed: MatchSeed? = nil, matchID: String? = nil) -> LiveLobby {
        let now = nowMs(transport)
        let me = LiveLobby.Member(id: transport.localPlayerID, profile: PlayerProfile.sanitizedWire(transport.localProfileCode),
                                  joinedAt: now)
        let lobby = LiveLobby(gameID: descriptor.id, rulesVersion: descriptor.rulesVersion,
                              matchID: matchID ?? MatchIDs.make(), seed: seed ?? .random(),
                              options: options, host: me, created: now)
        return store.mergeLiveLobby(lobby)
    }

    /// Joins (= ready): `joined ∪ {me}` merged with everything this device has seen for the match.
    static func join(_ lobby: LiveLobby, transport: MatchTransport, store: MatchStore) -> LiveLobby {
        var l = store.mergeLiveLobby(lobby)
        guard !l.contains(transport.localPlayerID) else { return l }
        l.join(.init(id: transport.localPlayerID, profile: PlayerProfile.sanitizedWire(transport.localProfileCode),
                     joinedAt: max(nowMs(transport), l.created)))
        return store.mergeLiveLobby(l)
    }

    /// The host cancels the lobby (sticky: every device that merges it sees it cancelled).
    static func cancel(_ lobby: LiveLobby, transport: MatchTransport, store: MatchStore) -> LiveLobby? {
        guard lobby.host == transport.localPlayerID else { return nil }
        var l = store.mergeLiveLobby(lobby)
        l.cancelled = true
        return store.mergeLiveLobby(l)
    }

    /// What happened to an incoming lobby packet (the reason feeds the live diagnostics).
    enum Receipt: Equatable {
        /// Merged into the store's union (the result; may equal what we had).
        case merged(LiveLobby)
        /// The match has already started on this device: lobby packets are ignored from then on.
        case started
        /// Couldn't be read (signature, game, rules version, sizes).
        case unreadable(String)
    }

    /// A lobby packet from another device: merged into the store (ignored once the match has started here).
    static func receipt(_ url: URL, descriptor: GameDescriptor, store: MatchStore) -> Receipt {
        let incoming: LiveLobby
        do { incoming = try LiveLobby.decode(url, descriptor: descriptor) } catch { return .unreadable("\(error)") }
        guard !store.hasLiveChain(match: incoming.matchID) else { return .started }
        return .merged(store.mergeLiveLobby(incoming))
    }

    /// `receipt` for callers that only need the merged lobby (nil = ignored / unreadable).
    static func receive(_ url: URL, descriptor: GameDescriptor, store: MatchStore) -> LiveLobby? {
        if case .merged(let lobby) = receipt(url, descriptor: descriptor, store: store) { return lobby }
        return nil
    }

    /// The outgoing message for a lobby (spoiler-free template bubble: "Dana is starting a game · Tap to join").
    static func turn(_ lobby: LiveLobby, descriptor: GameDescriptor, transport: MatchTransport,
                     iconDrawer: @escaping (CGContext, CGRect) -> Void) -> OutgoingTurn? {
        guard let url = try? lobby.url(senderID: transport.localPlayerID) else { return nil }
        let host = lobby.hostMember.flatMap { PlayerProfile(wire: $0.profile).name }
        let sub = lobby.cancelled ? "Game cancelled"
            : (host.map { "\($0) is starting a game · Tap to join" } ?? "New group game · Tap to join")
        let image = BubbleRenderer.image(descriptor: descriptor, scores: nil, finished: false, iconDrawer: iconDrawer)
        let bubble = BubbleContent(image: image, caption: descriptor.name, subcaption: sub, trailingCaption: nil,
                                   summary: "Played \(descriptor.name)", accessibilityLabel: "\(descriptor.name), \(sub)")
        var t = OutgoingTurn(url: url, gameID: descriptor.id, matchID: lobby.matchID, moveCount: 0, isFinished: false, bubble: bubble)
        t.isLobby = true
        return t
    }
}
