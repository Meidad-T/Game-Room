import UIKit
import ObjectiveC

/// Type-erased game. Everything outside a game's own folder talks to games through this.
public final class AnyGame {
    public let descriptor: GameDescriptor
    public var id: String { descriptor.id }
    /// `.party` = a one-phone `PartyGamePlugin` (see PartyGamePlugin.swift); match games keep the default.
    public private(set) var kind: GameKind = .match
    /// Party games only: builds the game's screen (`makePartyScreen`).
    private(set) var partyScreen: (@MainActor (PartyContext) -> UIViewController)?

    /// A one-phone party game: no rules, bubbles or messages. `makeHost` still answers safely (the party screen,
    /// closing through the transport) and `selfTest` returns a FAILING report, so a loop that forgot
    /// `GameCatalog.matchGames` fails loudly in tests instead of crashing.
    public init<P: PartyGamePlugin>(party plugin: P.Type) {
        descriptor = P.descriptor
        kind = .party
        partyScreen = { P.makeViewController(context: $0) }
        _host = { _, transport, _, _ in P.makeViewController(context: PartyContext(close: { [weak transport] in transport?.closeGame() })) }
        _icon = { ctx, rect in P.drawIcon(in: ctx, rect: rect) }
        _selfTest = { _ in
            var report = SelfTestReport(gameID: P.descriptor.id)
            report.failures = ["\(P.descriptor.id) is a party game (no GameRules): iterate GameCatalog.matchGames"]
            return report
        }
    }

    private let _host: @MainActor (MatchLaunch, MatchTransport, MatchStore, HostOptions) -> UIViewController
    private let _icon: @MainActor (CGContext, CGRect) -> Void
    private let _selfTest: (SelfTestConfig) -> SelfTestReport

    public init<P: GamePlugin>(_ plugin: P.Type) {
        descriptor = P.descriptor
        let makeGame: @MainActor (MatchLaunch, MatchTransport, MatchStore, HostOptions) -> UIViewController = { launch, transport, store, options in
            // Set before the host builds any chrome: games without a Daylight look stay in Dusk.
            let token = NSObject()
            Theme.setSceneOverride(P.supportsDaylight ? nil : .dusk, owner: token)
            defer { if P.supportsDaylight { Theme.clearSceneOverride(owner: ObjectIdentifier(token)) } }
            let vc = GameHostViewController<P>(launch: launch, transport: transport, store: store, options: options)
            vc.themeOverrideToken = token
            return vc
        }
        let start: @MainActor (LiveLobby, MatchTransport, MatchStore) -> OutgoingTurn? = { lobby, transport, store in
            guard let s = GameSession<P.Rules>.startLive(lobby, descriptor: P.descriptor, transport: transport, store: store),
                  let turn = s.outgoingTurn(names: [], iconDrawer: { P.drawIcon(in: $0, rect: $1) }) else { return nil }
            s.markDelivered()
            return turn
        }
        _liveStart = start
        _liveBot = { id, profile, store in LiveBotDevice<P>(playerID: id, profile: profile, store: store) }
        _host = { launch, transport, store, options in
            // LIVE games: a container that shows the lobby first, then the game (docs/specs/LIVE_PLAY.md).
            guard P.descriptor.live != nil else { return makeGame(launch, transport, store, options) }
            return LiveHostViewController(descriptor: P.descriptor, launch: launch, transport: transport, store: store,
                                          options: options, makeGame: makeGame, start: start,
                                          icon: { P.drawIcon(in: $0, rect: $1) })
        }
        _icon = { ctx, rect in P.drawIcon(in: ctx, rect: rect) }
        _selfTest = { config in SelfTest.run(P.Rules.self, descriptor: P.descriptor, config: config) }
        _liveSummary = { url in try LiveBubbleSummary.verified(P.Rules.self, url: url, descriptor: P.descriptor) }
    }

    /// Full-screen game UI for a new or received match.
    @MainActor public func makeHost(_ launch: MatchLaunch, transport: MatchTransport,
                                    store: MatchStore = .shared, options: HostOptions = HostOptions()) -> UIViewController {
        _host(launch, transport, store, options)
    }

    @MainActor public func drawIcon(in ctx: CGContext, rect: CGRect) { _icon(ctx, rect) }

    /// A live game (lobby, auto-send, timeouts): `descriptor.live != nil`.
    public var isLive: Bool { descriptor.live != nil }

    private var _liveStart: (@MainActor (LiveLobby, MatchTransport, MatchStore) -> OutgoingTurn?)?
    private var _liveBot: (@MainActor (String, String, MatchStore) -> LiveBotDriver)?

    /// LIVE: the host starts `lobby` (players = lobby order, at most `seats`) — the start packet to send, saved as the
    /// match's chain in `store`. nil if not allowed (not the host / too few players / already started / not live).
    @MainActor public func liveStart(_ lobby: LiveLobby, transport: MatchTransport, store: MatchStore) -> OutgoingTurn? {
        guard isLive else { return nil }
        return _liveStart?(lobby, transport, store)
    }

    /// LIVE: a headless bot "device" for this game (Lab demos): joins lobbies, plays its seat, claims timeouts.
    @MainActor public func makeLiveBot(playerID: String, profile: String, store: MatchStore) -> LiveBotDriver? {
        guard isLive else { return nil }
        return _liveBot?(playerID, profile, store)
    }

    /// Plays bot-vs-bot matches and checks the game contract (used by unit tests + Lab).
    public func selfTest(_ config: SelfTestConfig = SelfTestConfig()) -> SelfTestReport { _selfTest(config) }

    /// Live bubbles: fully verifies a message URL of this game (replays every move) and summarizes its final state.
    /// Not main-actor bound: transcript bubbles call it on a background queue. Games without rules throw.
    private var _liveSummary: ((URL) throws -> LiveBubbleSummary)?
    public func liveSummary(for url: URL) throws -> LiveBubbleSummary {
        guard let f = _liveSummary else { throw MatchError.unknownGame(id) }
        return try f(url)
    }
}

/// How the host should open a match.
public enum MatchLaunch {
    /// Start a new match; the local player takes seat 0 and plays first.
    case new(options: [String: String] = [:], seed: MatchSeed? = nil)
    /// Open a match from a message URL (received or our own sent one).
    case open(URL)
    /// Continue an unsent local turn.
    case resume(MatchStore.Pending)
}

/// Debug/automation switches for the host (Lab uses these; the extension uses defaults).
public struct HostOptions {
    public enum Autoplay { case off, localSeat }
    public var autoplay: Autoplay = .off
    /// Seconds to wait before a bot move / auto-send.
    public var autoDelay: TimeInterval = 0.6
    /// Automatically deliver the turn when it's complete (Lab autoplay).
    public var autoSend = false
    public init() {}
}

/// Finds every `GamePlugin` compiled into this binary. No registration list anywhere.
public enum GameCatalog {
    /// All games (including hidden ones), sorted for display.
    public static let all: [AnyGame] = discover()

    /// Games the picker shows to players.
    public static var visible: [AnyGame] { all.filter { !$0.descriptor.isHidden } }

    public static func game(id: String) -> AnyGame? { all.first { $0.id == id } }

    /// Problems found during discovery (duplicate ids, bad ids). Tests assert this is empty.
    public private(set) static var problems: [String] = []

    private static func discover() -> [AnyGame] {
        var info = Dl_info()
        let handle = UnsafeRawPointer(#dsohandle)
        guard dladdr(handle, &info) != 0, let image = info.dli_fname else { return [] }
        var count: UInt32 = 0
        guard let names = objc_copyClassNamesForImage(image, &count) else { return [] }
        defer { free(UnsafeMutableRawPointer(mutating: names)) }

        var found: [AnyGame] = []
        var seen = Set<String>()
        var issues: [String] = []
        for i in 0..<Int(count) {
            guard let cls = objc_getClass(names[i]) as? AnyClass,
                  let registrant = cls as? GameRegistrant.Type else { continue }
            let game = registrant.registration
            let id = game.id
            if !isValidID(id) { issues.append("Game id \"\(id)\" must be lowercase letters, digits and dashes.") }
            if seen.contains(id) { issues.append("Duplicate game id \"\(id)\" (\(NSStringFromClass(cls))).") ; continue }
            seen.insert(id)
            found.append(game)
        }
        problems = issues
        let order = GameCategory.allCases
        return found.sorted {
            let a = order.firstIndex(of: $0.descriptor.category)!, b = order.firstIndex(of: $1.descriptor.category)!
            if a != b { return a < b }
            if $0.descriptor.sortKey != $1.descriptor.sortKey { return $0.descriptor.sortKey < $1.descriptor.sortKey }
            return $0.descriptor.name < $1.descriptor.name
        }
    }

    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 32 && id.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }
}
