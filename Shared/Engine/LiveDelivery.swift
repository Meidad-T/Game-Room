import Foundation

// Delivery robustness for LIVE play (docs/specs/LIVE_PLAY.md §4 "Delivery robustness"): iOS only calls
// `didReceive` while our extension is active in that chat, and we can't watch it happen in the simulator. So every
// packet that arrives is either handed to the screen showing its match or KEPT for it (lobbies merge into the store's
// union, chains become the match's inbox candidate), the live screen polls every 2 s, and a hidden on-device log
// (`LiveDiagnostics`) records what iOS really delivered.

/// The hidden on-device log of live delivery: the last few things iOS delivered or we did (didReceive + accepted /
/// kept / dropped and why, poll hits, send ok / failed, sessions), so a real two-phone test can show what happened.
/// In memory only, nothing leaves the device; triple-tap the top of a live lobby / match to see it
/// (`LiveDiagnosticsView`). Harmless in release builds (a dozen short strings).
@MainActor
final class LiveDiagnostics {
    static let shared = LiveDiagnostics()
    /// Posted after every new event (the overlay refreshes).
    static let didChange = Notification.Name("GameRoomLiveDiagnosticsDidChange")

    struct Event: Equatable {
        let at: Date
        let text: String
    }

    let capacity: Int
    private(set) var events: [Event] = []

    init(capacity: Int = 12) { self.capacity = max(1, capacity) }

    func note(_ text: String, at date: Date = Date()) {
        events.append(Event(at: date, text: text))
        if events.count > capacity { events.removeFirst(events.count - capacity) }
        #if DEBUG
        NSLog("GameRoom live: \(text)")
        #endif
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// "14:02:31.4  didReceive lobby 3F9A12 → screen", oldest first.
    var lines: [String] { events.map { Self.stamp($0.at) + "  " + $0.text } }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.S"
        return f
    }()

    static func stamp(_ date: Date) -> String { formatter.string(from: date) }

    /// Short tag of an id (match ids, player ids, sessions): enough to compare two phones' logs.
    nonisolated static func tag(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "–" }
        return String(id.prefix(6)).uppercased()
    }

    /// "lobby 3F9A12 (2 in)" / "chain 3F9A12 #14" / "classic" / "unreadable".
    static func describe(_ url: URL?) -> String {
        guard let url else { return "no URL" }
        switch LiveLobby.kind(of: url) {
        case .lobby(let id)?: return "lobby \(tag(id))"
        case .match(let id)?: return "chain \(tag(id)) #\(MatchPacket.peek(url)?.moveCount ?? 0)"
        case nil: return "unreadable"
        }
    }
}

/// Where an incoming live packet goes (Messages `didReceive`) — testable without Messages.
@MainActor
enum LiveInbox {
    enum Route: Equatable {
        /// For the lobby / match on screen: hand it to `LiveReceiving.receiveLive`.
        case screen
        /// Not for the screen: kept for when that match opens / the screen polls (the reason says what was kept).
        case kept(String)
        /// Nothing to do with it (the reason feeds the diagnostics).
        case dropped(String)
    }

    /// Routes a packet that arrived from another device while `screenMatchID` is on screen (nil = no live screen).
    /// Lobby packets of other matches merge into `store`'s union (so the lobby shows them whenever it opens); chains
    /// are kept as the match's inbox candidate (`MatchStore.liveInboxURL`). Nothing is trusted here: the screen
    /// verifies + integrates.
    static func route(_ url: URL?, screenMatchID: String?, store: MatchStore,
                      descriptor: (String) -> GameDescriptor? = { GameCatalog.game(id: $0)?.descriptor }) -> Route {
        guard let url else { return .dropped("no URL") }
        guard let kind = LiveLobby.kind(of: url) else { return .dropped("unreadable or bad signature") }
        let matchID: String
        let isLobby: Bool
        switch kind {
        case .lobby(let id): matchID = id; isLobby = true
        case .match(let id): matchID = id; isLobby = false
        }
        if matchID == screenMatchID { return .screen }
        guard let gameID = MatchPacket.gameID(in: url), let d = descriptor(gameID), d.live != nil else {
            return .dropped("not a live game")
        }
        let why = screenMatchID.map { "screen shows \(LiveDiagnostics.tag($0))" } ?? "no live screen"
        guard isLobby else {
            store.saveLiveInbox(match: matchID, url: url)
            return .kept("chain kept, \(why)")
        }
        switch LiveLobbyFlow.receipt(url, descriptor: d, store: store) {
        case .merged(let lobby): return .kept("lobby stored (\(lobby.members.count) in), \(why)")
        case .started: return .dropped("lobby after start")
        case .unreadable(let e): return .dropped("lobby unreadable: \(e)")
        }
    }
}
