import XCTest
@testable import GameRoomLab

// Delivery robustness of the live lobby (docs/specs/LIVE_PLAY.md §4): two virtual phones, each with its own store,
// transport and the real `LiveHostViewController` Messages would show. Packets travel the ways iOS may (or may not)
// deliver them: `didReceive` to the screen, `didReceive` while another / no screen is up (kept in the store), or not at
// all — then the 2 s poll finds them (the selected message, the store's union / inbox).

@MainActor final class LDTransport: MatchTransport {
    let id: String
    var sendOK = true
    var sent: [OutgoingTurn] = []
    /// What Messages would show as the conversation's selected message (polled).
    var observed: [URL] = []
    var remotes: [String] = []
    init(_ id: String) { self.id = id }
    var localPlayerID: String { id }
    var conversationKey: String { "ld" }
    var remotePlayerIDs: [String] { remotes }
    var countsRecords: Bool { false }
    var sendTitle: String { "Send" }
    var localProfileCode: String { PlayerProfile(avatar: nil, name: id.capitalized).wire }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { playerID }
    func deliver(_ turn: OutgoingTurn) { sent.append(turn) }
    func deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void) {
        sent.append(turn)
        completion(sendOK)
    }
    func observedLivePackets(match: String) -> [URL] { observed.filter { MatchPacket.peek($0)?.matchID == match } }
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}

/// One virtual phone.
@MainActor final class LDDevice {
    let transport: LDTransport
    let store: MatchStore

    init(_ id: String, test: String) {
        transport = LDTransport(id)
        store = MatchStore(defaults: UserDefaults(suiteName: "gr-live-delivery-tests")!, prefix: "ld.\(test).\(id).")
        store.reset()
    }

    /// Opens the live screen like Messages does (laid out, appeared: a new lobby goes out, the poll starts).
    func open(_ launch: MatchLaunch, game: AnyGame) throws -> LiveHostViewController {
        let vc = try XCTUnwrap(game.makeHost(launch, transport: transport, store: store) as? LiveHostViewController)
        vc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        vc.view.layoutIfNeeded()
        vc.viewDidAppear(false)
        return vc
    }

    var lastSent: URL? { transport.sent.last?.url }
}

@MainActor final class LiveDeliveryTests: XCTestCase {
    private func pileUp() throws -> AnyGame { try XCTUnwrap(GameCatalog.game(id: "pile-up")) }

    /// Host creates a lobby, the friend opens the bubble and joins.
    private func hostAndJoin(_ test: String) throws -> (host: LDDevice, friend: LDDevice, hostVC: LiveHostViewController,
                                                         friendVC: LiveHostViewController, lobbyURL: URL, joinURL: URL) {
        let game = try pileUp()
        let host = LDDevice("host", test: test), friend = LDDevice("friend", test: test)
        host.transport.remotes = ["friend"]
        friend.transport.remotes = ["host"]
        let hostVC = try host.open(.new(), game: game)
        let lobbyTurn = try XCTUnwrap(host.transport.sent.last)
        XCTAssertTrue(lobbyTurn.isLobby, "the new lobby goes out when the screen is up")
        let friendVC = try friend.open(.open(lobbyTurn.url), game: game)
        let lobby = try XCTUnwrap(friendVC.lobbyScreen)
        XCTAssertFalse(lobby.lobby.contains("friend"))
        lobby.onJoin?()
        XCTAssertEqual(lobby.lobby.members.map(\.id), ["host", "friend"], "the joiner sees their own Ready at once")
        let joinURL = try XCTUnwrap(friend.lastSent)
        XCTAssertEqual(LiveLobby.kind(of: joinURL), .lobby(matchID: try XCTUnwrap(hostVC.liveMatchID)))
        return (host, friend, hostVC, friendVC, lobbyTurn.url, joinURL)
    }

    func testJoinDeliveredToTheHostScreenUpdatesItAtOnce() throws {
        let t = try hostAndJoin("live")
        XCTAssertEqual(LiveInbox.route(t.joinURL, screenMatchID: t.hostVC.liveMatchID, store: t.host.store), .screen)
        t.hostVC.receiveLive(t.joinURL)
        let lobby = try XCTUnwrap(t.hostVC.lobbyScreen)
        XCTAssertEqual(lobby.lobby.members.map(\.id), ["host", "friend"])
        // The same packet again (didReceive + the poll, or Messages redelivering) is a no-op.
        XCTAssertFalse(lobby.update(lobby.lobby))
        let before = LiveDiagnostics.shared.events.count
        t.hostVC.refreshLive()
        XCTAssertEqual(LiveDiagnostics.shared.events.count, before, "nothing new: the poll stays quiet")
        XCTAssertEqual(lobby.lobby.members.count, 2)
    }

    func testMissedDidReceiveIsCaughtByThePoll() throws {
        let t = try hostAndJoin("poll")
        // iOS never called didReceive, but Messages refreshed the selected message (same session).
        XCTAssertEqual(t.hostVC.lobbyScreen?.lobby.members.count, 1)
        t.host.transport.observed = [t.lobbyURL, t.joinURL]
        t.hostVC.refreshLive()
        XCTAssertEqual(t.hostVC.lobbyScreen?.lobby.members.map(\.id), ["host", "friend"])
        XCTAssertTrue(LiveDiagnostics.shared.lines.contains { $0.contains("poll hit") })
        let before = LiveDiagnostics.shared.events.count
        t.hostVC.refreshLive()
        t.hostVC.refreshLive()
        XCTAssertEqual(LiveDiagnostics.shared.events.count, before, "already integrated: fed once")
    }

    func testPacketsForNoScreenAreKeptAndPickedUp() throws {
        let t = try hostAndJoin("kept")
        let id = try XCTUnwrap(t.hostVC.liveMatchID)
        // didReceive fired while no live screen was up (or in another instance): the union keeps the join.
        guard case .kept(let why) = LiveInbox.route(t.joinURL, screenMatchID: nil, store: t.host.store) else {
            return XCTFail("a join for no screen must be kept")
        }
        XCTAssertTrue(why.contains("lobby stored (2 in)"), why)
        XCTAssertEqual(t.host.store.liveLobby(match: id)?.members.count, 2)
        // The screen that's up picks the store up on its next poll...
        t.hostVC.refreshLive()
        XCTAssertEqual(t.hostVC.lobbyScreen?.lobby.members.count, 2)
        // ...and a screen opened later (tapping my own older bubble) shows it straight away.
        let reopened = try t.host.open(.open(t.lobbyURL), game: try pileUp())
        XCTAssertEqual(reopened.lobbyScreen?.lobby.members.map(\.id), ["host", "friend"])
    }

    func testStartReachesAJoinerThroughTheInboxPoll() throws {
        let t = try hostAndJoin("start")
        t.hostVC.receiveLive(t.joinURL)
        let start = try XCTUnwrap(t.hostVC.lobbyScreen)
        start.onStart?()
        XCTAssertNotNil(t.hostVC.gameHost, "the host's game is up")
        XCTAssertNil(t.hostVC.lobbyScreen)
        let startTurn = try XCTUnwrap(t.host.transport.sent.last)
        XCTAssertFalse(startTurn.isLobby)
        // The friend's didReceive went to another instance: the chain waits in the inbox, the lobby's poll opens it.
        guard case .kept = LiveInbox.route(startTurn.url, screenMatchID: nil, store: t.friend.store) else {
            return XCTFail("the start must be kept for the lobby")
        }
        XCTAssertNotNil(t.friendVC.lobbyScreen)
        t.friendVC.refreshLive()
        XCTAssertNil(t.friendVC.lobbyScreen, "the start opened the game")
        XCTAssertNotNil(t.friendVC.gameHost)
        // Late lobby packets after the start are dropped (with a reason) instead of reopening a lobby.
        XCTAssertEqual(LiveInbox.route(t.joinURL, screenMatchID: nil, store: t.host.store), .dropped("lobby after start"))
    }

    func testAJoinThatCouldOnlyBeStagedSaysTapSend() throws {
        let game = try pileUp()
        let host = LDDevice("host", test: "staged"), friend = LDDevice("friend", test: "staged")
        let hostVC = try host.open(.new(), game: game)
        XCTAssertEqual(hostVC.lobbyScreen?.isSendHintVisible, false, "sent fine: no hint")
        friend.transport.sendOK = false
        let friendVC = try friend.open(.open(try XCTUnwrap(host.lastSent)), game: game)
        let lobby = try XCTUnwrap(friendVC.lobbyScreen)
        lobby.onJoin?()
        XCTAssertTrue(lobby.lobby.contains("friend"), "Ready shows even if Messages only staged the join")
        XCTAssertTrue(lobby.isSendHintVisible, "Tap Send to share")

        let host2 = LDDevice("host2", test: "staged")
        host2.transport.sendOK = false
        let staged = try host2.open(.new(), game: game)
        XCTAssertEqual(staged.lobbyScreen?.isSendHintVisible, true, "the host's own lobby too")
    }

    func testRouteReasons() throws {
        let t = try hostAndJoin("route")
        let store = t.host.store
        XCTAssertEqual(LiveInbox.route(nil, screenMatchID: nil, store: store), .dropped("no URL"))
        XCTAssertEqual(LiveInbox.route(URL(string: "https://example.com/?g=pile-up&d=AAAA&t=BBBB"), screenMatchID: nil, store: store),
                       .dropped("unreadable or bad signature"))
        // A classic (turn-based) game's packet isn't live: nothing kept.
        let classic = try XCTUnwrap(GameCatalog.game(id: "four-in-a-row"))
        let s = GameSession<FourInARowRules>.make(.new(), descriptor: classic.descriptor, transport: t.host.transport, store: store)
        let classicURL = try MatchCodec.encode(s.record, finalState: s.current, senderID: "host")
        XCTAssertEqual(LiveInbox.route(classicURL, screenMatchID: nil, store: store), .dropped("not a live game"))
        guard case .kept(let why) = LiveInbox.route(t.joinURL, screenMatchID: "another-match", store: store) else {
            return XCTFail("a join for another screen is kept")
        }
        XCTAssertTrue(why.contains("screen shows ANOTHE"), why)
    }

    func testPollRunsOnlyWhileTheScreenIsUp() throws {
        let game = try pileUp()
        let host = LDDevice("host", test: "timer")
        let vc = try host.open(.new(), game: game)
        XCTAssertTrue(vc.isPolling)
        vc.viewDidDisappear(false)
        XCTAssertFalse(vc.isPolling)
    }

    func testDiagnosticsKeepTheLastEventsAndShowThem() throws {
        let d = LiveDiagnostics(capacity: 12)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<15 { d.note("event \(i)", at: t0.addingTimeInterval(Double(i))) }
        XCTAssertEqual(d.events.count, 12)
        XCTAssertEqual(d.events.first?.text, "event 3")
        XCTAssertEqual(d.events.last?.text, "event 14")
        XCTAssertTrue(d.lines.last?.hasSuffix("  event 14") == true)
        XCTAssertEqual(LiveDiagnostics.tag("3f9a12bc-dead"), "3F9A12")
        XCTAssertEqual(LiveDiagnostics.tag(nil), "–")

        let host = LDDevice("host", test: "diag")
        let vc = try host.open(.new(), game: try pileUp())
        LiveDiagnostics.shared.note("didReceive lobby TEST01 → screen")
        XCTAssertFalse(vc.isShowingDiagnostics)
        vc.toggleDiagnostics()
        XCTAssertTrue(vc.isShowingDiagnostics)
        let panel = try XCTUnwrap(vc.view.subviews.compactMap { $0 as? LiveDiagnosticsView }.first)
        XCTAssertTrue(panel.text.contains("didReceive lobby TEST01 → screen"), panel.text)
        XCTAssertTrue(panel.text.hasPrefix("me HOST · lobby "), panel.text)
        XCTAssertIdentical(vc.view.subviews.last, panel, "on top of the lobby")
        vc.toggleDiagnostics()
        XCTAssertFalse(vc.isShowingDiagnostics)
    }
}
