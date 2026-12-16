import XCTest
@testable import GameRoomLab

/// Local records (RecordBook), the per-chat key, and the display-only friend-profile cache.
@MainActor
final class RecordTests: XCTestCase {
    private typealias R = FourInARowRules
    private var d: GameDescriptor { FourInARowGame.descriptor }
    private var suite: UserDefaults { UserDefaults(suiteName: "gr-tests-records")! }

    private func store(_ prefix: String) -> MatchStore {
        let s = MatchStore(defaults: suite, prefix: prefix)
        s.reset()
        return s
    }

    /// Plays Four in a Row between two "phones" passing URLs back and forth. `seat0Wins`: seat 0 stacks column 0
    /// (wins on move 7); otherwise seat 1 stacks column 1 (wins on move 8). Returns every URL sent, in order.
    @discardableResult
    private func play(_ a: RecordTransport, _ sa: MatchStore, _ b: RecordTransport, _ sb: MatchStore,
                      seat0Wins: Bool = true) throws -> [URL] {
        let cols0 = seat0Wins ? [0, 0, 0, 0] : [0, 2, 0, 2]
        var urls: [URL] = []
        var session = GameSession<R>.make(.new(), descriptor: d, transport: a, store: sa)
        var move = 0
        while true {
            let seat = move % 2
            XCTAssertNil(session.problem)
            let c = seat == 0 ? cols0[move / 2] : 1
            XCTAssertNotNil(session.submit(.init(c: c)), "move \(move)")
            let t = try XCTUnwrap(session.outgoingTurn(names: ["A", "B"], iconDrawer: { _, _ in }))
            session.markDelivered()
            (seat == 0 ? sa : sb).confirmSent(t.url)
            urls.append(t.url)
            move += 1
            if t.isFinished { break }
            let (next, nextStore) = seat == 0 ? (b, sb) : (a, sa)
            session = GameSession<R>.make(.open(t.url), descriptor: d, transport: next, store: nextStore)
        }
        return urls
    }

    // MARK: Counting

    func testOutcomeMapping() {
        XCTAssertEqual(RecordBook.Outcome(.win(0), localSeat: 0), .win)
        XCTAssertEqual(RecordBook.Outcome(.win(1), localSeat: 0), .loss)
        XCTAssertEqual(RecordBook.Outcome(.win(0), localSeat: 1), .loss)
        XCTAssertEqual(RecordBook.Outcome(.win(1), localSeat: 1), .win)
        XCTAssertEqual(RecordBook.Outcome(.draw, localSeat: 0), .draw)
        XCTAssertEqual(WinLoss(wins: 5, losses: 3).short, "5–3")
        XCTAssertEqual(WinLoss(wins: 5, losses: 3, draws: 1).short, "5–3–1")
    }

    func testOwnFinishCountsOnceAcrossDeliverAndReopen() throws {
        let sa = store("t.r1a."), sb = store("t.r1b.")
        let a = RecordTransport(id: "p1", chat: "chat-ab", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: "chat-ba", remotes: ["r-a"])
        let urls = try play(a, sa, b, sb)
        let book = sa.records
        XCTAssertEqual(book.lifetime(game: d.id), WinLoss(wins: 1))
        XCTAssertEqual(book.chat("chat-ab")?.total, WinLoss(wins: 1))
        XCTAssertEqual(book.rival("p2")?.total, WinLoss(wins: 1))
        XCTAssertEqual(book.rival("p2")?.games[d.id], WinLoss(wins: 1))
        XCTAssertEqual(sa.record(game: d.id), WinLoss(wins: 1), "MatchStore.record(game:) forwards to the book")
        // Re-opening my own final bubble (twice) doesn't count again.
        for _ in 0..<2 {
            let s = GameSession<R>.make(.open(urls.last!), descriptor: d, transport: a, store: sa)
            XCTAssertNil(s.problem)
            XCTAssertTrue(s.phase.isFinished)
        }
        XCTAssertEqual(book.lifetime(game: d.id), WinLoss(wins: 1))
        XCTAssertEqual(book.rival("p2")?.total, WinLoss(wins: 1))
    }

    func testFriendFinishCountsOnceWatched() throws {
        let sa = store("t.r2a."), sb = store("t.r2b.")
        let a = RecordTransport(id: "p1", chat: "chat-ab", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: "chat-ba", remotes: ["r-a"])
        let urls = try play(a, sa, b, sb)
        // B hasn't opened the final bubble yet: nothing counted on B's phone.
        XCTAssertEqual(sb.records.lifetime(game: d.id), WinLoss())
        // Opened but not watched yet (collapsed mid-replay): still nothing, so the drawer can't spoil the result.
        let opened = GameSession<R>.make(.open(urls.last!), descriptor: d, transport: b, store: sb)
        XCTAssertEqual(sb.records.lifetime(game: d.id), WinLoss())
        XCTAssertEqual(sb.records.rival("p1")?.total.played ?? 0, 0)
        opened.noteWatchedAll()
        for _ in 0..<2 { GameSession<R>.make(.open(urls.last!), descriptor: d, transport: b, store: sb).noteWatchedAll() }
        XCTAssertEqual(sb.records.lifetime(game: d.id), WinLoss(losses: 1))
        XCTAssertEqual(sb.records.rival("p1")?.total, WinLoss(losses: 1))
        XCTAssertEqual(sb.records.chat("chat-ba")?.total, WinLoss(losses: 1))
    }

    func testSpectatorStaleAndForgedDontCount() throws {
        let sa = store("t.r3a."), sb = store("t.r3b.")
        let a = RecordTransport(id: "p1", chat: "c", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: "c", remotes: ["r-a"])
        let urls = try play(a, sa, b, sb)
        let final = urls.last!

        // A third person opening it is a spectator.
        let sc = store("t.r3c.")
        let c = RecordTransport(id: "p3", chat: "g", remotes: ["r-a", "r-b"])
        let spect = GameSession<R>.make(.open(final), descriptor: d, transport: c, store: sc)
        XCTAssertNil(spect.localSeat)
        XCTAssertEqual(sc.records.total, WinLoss())
        XCTAssertNil(spect.recordLine())

        // A stale open (this device already saw more moves) doesn't count.
        let sd = store("t.r3d.")
        sd.noteSeen(match: try XCTUnwrap(MatchPacket.peek(final)).matchID, moveCount: 99)
        let stale = GameSession<R>.make(.open(final), descriptor: d, transport: b, store: sd)
        XCTAssertEqual(stale.problem, .stale)
        XCTAssertEqual(sd.records.total, WinLoss())

        // A tampered packet doesn't count.
        let se = store("t.r3e.")
        let tampered = URL(string: final.absoluteString.replacingOccurrences(of: "g=four-in-a-row", with: "g=hoops"))!
        let bad = GameSession<R>.make(.open(tampered), descriptor: d, transport: b, store: se)
        XCTAssertNotNil(bad.problem)
        XCTAssertEqual(se.records.total, WinLoss())

        // Someone else's message with new moves for MY seat (forged seat) doesn't count either.
        let sf = store("t.r3f.")
        let me = RecordTransport(id: "p1", chat: "c", remotes: ["r-b"])
        let first = GameSession<R>.make(.new(), descriptor: d, transport: me, store: sf)
        XCTAssertNotNil(first.submit(.init(c: 3)))
        let t1 = try XCTUnwrap(first.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        first.markDelivered()
        sf.confirmSent(t1.url)
        let matchID = try XCTUnwrap(MatchPacket.peek(t1.url)).matchID
        var forgedRecord = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: matchID, seed: MatchSeed(5),
                                          players: ["p1", "p2"], options: [:], moves: [])
        for i in 0..<7 { forgedRecord.moves.append(.init(seat: i % 2, move: .init(c: i % 2 == 0 ? 0 : 1))) }
        let forgedURL = try MatchCodec.encode(forgedRecord, finalState: try MatchEngine.replay(forgedRecord).last!, senderID: "p2")
        let forged = GameSession<R>.make(.open(forgedURL), descriptor: d, transport: me, store: sf)
        XCTAssertEqual(forged.problem, .error(.forgedSeat))
        XCTAssertEqual(sf.records.total, WinLoss())
    }

    func testDrawCounts() {
        let book = store("t.r4.").records
        XCTAssertTrue(book.record(.init(gameID: "g", matchID: "m1", outcome: .draw, opponents: ["x"], chat: "c")))
        XCTAssertFalse(book.record(.init(gameID: "g", matchID: "m1", outcome: .win, opponents: ["x"], chat: "c")))
        XCTAssertEqual(book.lifetime(game: "g"), WinLoss(draws: 1))
        XCTAssertEqual(book.chat("c")?.total, WinLoss(draws: 1))
        XCTAssertEqual(book.rival("x")?.games["g"], WinLoss(draws: 1))
    }

    func testLabSharedStoreCountsPlayerOneOnly() throws {
        for seat0Wins in [true, false] {
            let s = store("t.r5.")
            let p1 = RecordTransport(id: "lab-player-1", chat: "lab", remotes: ["lab-remote-2"])
            let p2 = RecordTransport(id: "lab-player-2", chat: "lab", remotes: ["lab-remote-1"])
            p2.counts = false
            let urls = try play(p1, s, p2, s, seat0Wins: seat0Wins)
            // Whoever made the final move, the other player opens it too (pass & play).
            let last = seat0Wins ? p2 : p1
            GameSession<R>.make(.open(urls.last!), descriptor: d, transport: last, store: s).noteWatchedAll()
            XCTAssertEqual(s.records.lifetime(game: d.id), seat0Wins ? WinLoss(wins: 1) : WinLoss(losses: 1))
            XCTAssertEqual(s.records.rival("lab-player-2")?.total.played, 1)
            XCTAssertNil(s.records.rival("lab-player-1"), "Player 2's point of view is never recorded")
        }
    }

    func testRematchCountsSeparately() throws {
        let sa = store("t.r6a."), sb = store("t.r6b.")
        let a = RecordTransport(id: "p1", chat: "c", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: "c2", remotes: ["r-a"])
        try play(a, sa, b, sb)
        let lost = try play(a, sa, b, sb, seat0Wins: false)
        GameSession<R>.make(.open(lost.last!), descriptor: d, transport: a, store: sa).noteWatchedAll()   // B's winning move reaches me
        try play(a, sa, b, sb)
        XCTAssertEqual(sa.records.rival("p2")?.games[d.id], WinLoss(wins: 2, losses: 1))
        XCTAssertEqual(sa.records.lifetime(game: d.id).played, 3)
    }

    func testLegacyStatsMigrateOnce() throws {
        let s0 = store("t.mig.")
        _ = s0
        suite.set(try JSONEncoder().encode(WinLoss(wins: 2, losses: 1)), forKey: "t.mig.stats.hoops")
        suite.set(true, forKey: "t.mig.done.m1")
        let s1 = MatchStore(defaults: suite, prefix: "t.mig.")
        XCTAssertEqual(s1.records.lifetime(game: "hoops"), WinLoss(wins: 2, losses: 1))
        XCTAssertEqual(s1.record(game: "hoops"), WinLoss(wins: 2, losses: 1))
        XCTAssertFalse(s1.records.record(.init(gameID: "hoops", matchID: "m1", outcome: .win, opponents: [], chat: "")),
                       "a match the old store already counted isn't counted again")
        XCTAssertTrue(s1.records.record(.init(gameID: "hoops", matchID: "m2", outcome: .win, opponents: [], chat: "")))
        let s2 = MatchStore(defaults: suite, prefix: "t.mig.")
        XCTAssertEqual(s2.records.lifetime(game: "hoops"), WinLoss(wins: 3, losses: 1), "migrates once, never doubles")
    }

    func testCountedRingBoundedLifetimeNot() {
        let book = store("t.r7.").records
        for i in 0..<2100 {
            book.record(.init(gameID: "g", matchID: "m\(i)", outcome: i % 2 == 0 ? .win : .loss,
                              opponents: ["opp\(i % 350)"], chat: "chat\(i % 130)"))
        }
        XCTAssertEqual(book.countedCount, RecordBook.maxCounted)
        XCTAssertEqual(book.lifetime(game: "g").played, 2100)
        XCTAssertLessThanOrEqual(book.chatCount, RecordBook.maxChats)
        XCTAssertLessThanOrEqual(book.rivalCount, RecordBook.maxRivals)
        XCTAssertTrue(book.isCounted("m2099"))
        XCTAssertFalse(book.isCounted("m0"), "the oldest ids roll off")
        // Oversized / empty ids from a packet are never stored.
        XCTAssertFalse(book.record(.init(gameID: "g", matchID: String(repeating: "x", count: 65), outcome: .win, opponents: [], chat: "")))
        XCTAssertFalse(book.record(.init(gameID: "g", matchID: "", outcome: .win, opponents: [], chat: "")))
        book.notePlayers(players: ["me", String(repeating: "y", count: 200)], profiles: ["", "v1.bg1"], local: "me", chat: "c",
                         remotes: ["r"], senderRemote: nil, senderPlayer: nil, holdsSeat: true)
        XCTAssertNil(book.person(String(repeating: "y", count: 200)))
        for i in 0..<320 {
            book.notePlayers(players: ["me", "friend\(i)"], profiles: ["", ""], local: "me", chat: "c\(i)", remotes: ["r\(i)"],
                             senderRemote: nil, senderPlayer: nil, holdsSeat: true)
        }
        XCTAssertLessThanOrEqual(book.peopleCount, RecordBook.maxPeople)
    }

    // MARK: Chat key (the cross-chat unsent-turn bug)

    func testChatKeyOrderIndependent() {
        let k = RecordBook.chatKey(local: "L", remotes: ["A", "B", "C"])
        XCTAssertEqual(k, RecordBook.chatKey(local: "L", remotes: ["C", "A", "B"]))
        XCTAssertEqual(k, RecordBook.chatKey(local: "L", remotes: ["b", "c", "a", "A"]), "case and duplicates don't matter")
        XCTAssertNotEqual(k, RecordBook.chatKey(local: "L", remotes: ["A", "B"]))
        XCTAssertNotEqual(RecordBook.chatKey(local: "L", remotes: ["A"]), RecordBook.chatKey(local: "L", remotes: ["B"]))
        XCTAssertNotEqual(k, RecordBook.chatKey(local: "M", remotes: ["A", "B", "C"]))
        XCTAssertNotEqual(RecordBook.chatKey(local: "L", remotes: []), RecordBook.chatKey(local: "L", remotes: ["A"]))
        XCTAssertLessThanOrEqual(k.count, 64)
        XCTAssertTrue(k.hasPrefix("c1."))
    }

    /// An unsent turn in chat A must not be resumed in chat B; one saved under the OLD key (the local id) stops
    /// matching in the picker but is still restored when its bubble is tapped.
    func testUnsentTurnIsPerChatAndOldKeyStillRestoresFromBubble() throws {
        let sa = store("t.r8a."), sb = store("t.r8b.")
        let chatA = RecordBook.chatKey(local: "p2", remotes: ["r-a"])
        let chatB = RecordBook.chatKey(local: "p2", remotes: ["r-c"])
        let a = RecordTransport(id: "p1", chat: "x", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: chatA, remotes: ["r-a"])
        let s1 = GameSession<R>.make(.new(), descriptor: d, transport: a, store: sa)
        XCTAssertNotNil(s1.submit(.init(c: 3)))
        let t1 = try XCTUnwrap(s1.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        s1.markDelivered()
        // B plays a turn but doesn't send it.
        let s2 = GameSession<R>.make(.open(t1.url), descriptor: d, transport: b, store: sb)
        XCTAssertNotNil(s2.submit(.init(c: 4)))
        XCTAssertEqual(sb.unsentTurn(game: d.id, conversation: chatA)?.baseCount, 1)
        XCTAssertNil(sb.unsentTurn(game: d.id, conversation: chatB), "chat A's unsent turn must not resume in chat B")
        // The same turn saved by an older build under the local id.
        var p = try XCTUnwrap(sb.pending(match: s2.record.matchID))
        p.conversation = "p2"
        sb.savePending(p)
        XCTAssertNil(sb.unsentTurn(game: d.id, conversation: chatA))
        let reopened = GameSession<R>.make(.open(t1.url), descriptor: d, transport: b, store: sb)
        XCTAssertNil(reopened.problem)
        XCTAssertEqual(reopened.moveCount, 2, "tapping the bubble still restores the unsent turn (no redo)")
        XCTAssertTrue(reopened.hasUnsentMoves)
    }

    // MARK: Friend cache (display only)

    private var danaProfile: String { PlayerProfile(avatar: AvatarParts(background: 7, hair: 12), name: "Dana").wire }

    /// Dana (p2) answers my match in our chat: her profile is learned on my phone.
    private func learnDana(chat: String, remotes: [String], sender: String?, sa: MatchStore, sb: MatchStore,
                           danaProfile: String? = nil) throws {
        let me = RecordTransport(id: "p1", chat: chat, remotes: remotes)
        let dana = RecordTransport(id: "p2", chat: "dana-side", remotes: ["r-me"])
        dana.profile = danaProfile ?? self.danaProfile
        let s1 = GameSession<R>.make(.new(), descriptor: d, transport: me, store: sa)
        XCTAssertNotNil(s1.submit(.init(c: 3)))
        let t1 = try XCTUnwrap(s1.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        s1.markDelivered()
        let s2 = GameSession<R>.make(.open(t1.url), descriptor: d, transport: dana, store: sb)
        XCTAssertNotNil(s2.submit(.init(c: 4)))
        let t2 = try XCTUnwrap(s2.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        s2.markDelivered()
        me.sender = sender
        let back = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: sa)
        XCTAssertNil(back.problem)
    }

    func testHintPrefillsEmptySeatOnly() throws {
        let sa = store("t.r9a."), sb = store("t.r9b.")
        try learnDana(chat: "c", remotes: ["r2"], sender: "r2", sa: sa, sb: sb)
        let me = RecordTransport(id: "p1", chat: "c", remotes: ["r2"])
        let s = GameSession<R>.make(.new(), descriptor: d, transport: me, store: sa)
        XCTAssertEqual(s.profile(for: 1), "", "nobody stamped seat 1")
        XCTAssertEqual(s.displayProfile(for: 1), danaProfile, "1:1 chat: the open seat shows Dana")
        XCTAssertEqual(s.displayProfile(for: 0), me.localProfileCode)
        // The hint never travels.
        XCTAssertNotNil(s.submit(.init(c: 2)))
        let t = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        let sent = try MatchCodec.decode(try MatchPacket.open(t.url), as: R.self, descriptor: d)
        XCTAssertEqual(sent.record.profiles[1], "")
        XCTAssertEqual(sent.record.players[1], "")

        // Group chat: anyone may claim the open seat, so no pre-fill.
        let group = RecordTransport(id: "p1", chat: "g", remotes: ["r2", "r3"])
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: group, store: sa).displayProfile(for: 1), "")
        // Another 1:1 chat with the same contact (remote ids are per contact): recognized through the remote map.
        let other = RecordTransport(id: "p1", chat: "c-other", remotes: ["r2"])
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: other, store: sa).displayProfile(for: 1), danaProfile)
        // A different contact: nothing.
        let stranger = RecordTransport(id: "p1", chat: "c-new", remotes: ["r9"])
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: stranger, store: sa).displayProfile(for: 1), "")
        // Not counted here (the Lab's Player 2): no hint either.
        let lab = RecordTransport(id: "p1", chat: "c", remotes: ["r2"])
        lab.counts = false
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: lab, store: sa).displayProfile(for: 1), "")
    }

    /// Dana is first seen in a GROUP chat (her message's sender id pairs with the packet sender); my 1:1 chat with
    /// her then pre-fills her face.
    func testCrossChatRecognitionViaRemoteMap() throws {
        let sa = store("t.r10a."), sb = store("t.r10b.")
        try learnDana(chat: "group", remotes: ["r2", "r3"], sender: "r2", sa: sa, sb: sb)
        XCTAssertEqual(sa.records.friendID(chat: "one-to-one", remotes: ["r2"]), "p2")
        XCTAssertNil(sa.records.friendID(chat: "one-to-one", remotes: ["r3"]))
        let me = RecordTransport(id: "p1", chat: "one-to-one", remotes: ["r2"])
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: me, store: sa).displayProfile(for: 1), danaProfile)
        // Without a sender id a group chat can't tell who's who.
        let sc = store("t.r10c."), sd = store("t.r10d.")
        try learnDana(chat: "group", remotes: ["r2", "r3"], sender: nil, sa: sc, sb: sd)
        XCTAssertNil(sc.records.friendID(chat: "one-to-one", remotes: ["r2"]))
        // A sender that isn't in this chat is ignored.
        let se = store("t.r10e."), sf = store("t.r10f.")
        try learnDana(chat: "group", remotes: ["r2", "r3"], sender: "r7", sa: se, sb: sf)
        XCTAssertNil(se.records.friendID(chat: "x", remotes: ["r7"]))
    }

    func testClearedAvatarClearsHint() throws {
        let sa = store("t.r11a."), sb = store("t.r11b.")
        try learnDana(chat: "c", remotes: ["r2"], sender: "r2", sa: sa, sb: sb)
        XCTAssertEqual(sa.records.friendHint(chat: "c", remotes: ["r2"]), danaProfile)
        try learnDana(chat: "c", remotes: ["r2"], sender: "r2", sa: sa, sb: sb, danaProfile: "")
        XCTAssertNil(sa.records.friendHint(chat: "c", remotes: ["r2"]))
        let me = RecordTransport(id: "p1", chat: "c", remotes: ["r2"])
        XCTAssertEqual(GameSession<R>.make(.new(), descriptor: d, transport: me, store: sa).displayProfile(for: 1), "")
    }

    func testClaimedSeatIgnoresHint() throws {
        let sa = store("t.r12a."), sb = store("t.r12b.")
        try learnDana(chat: "c", remotes: ["r2"], sender: "r2", sa: sa, sb: sb)
        // Someone (no profile) claims seat 1 of a new match in this chat: their own (empty) stamp shows.
        let me = RecordTransport(id: "p1", chat: "c", remotes: ["r2"])
        let other = RecordTransport(id: "p9", chat: "z", remotes: ["r-me"])
        other.profile = ""
        let s1 = GameSession<R>.make(.new(), descriptor: d, transport: me, store: sa)
        XCTAssertNotNil(s1.submit(.init(c: 3)))
        let t1 = try XCTUnwrap(s1.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        s1.markDelivered()
        let s2 = GameSession<R>.make(.open(t1.url), descriptor: d, transport: other, store: store("t.r12c."))
        XCTAssertNotNil(s2.submit(.init(c: 4)))
        let t2 = try XCTUnwrap(s2.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        let back = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: sa)
        XCTAssertEqual(back.record.players[1], "p9")
        XCTAssertEqual(back.displayProfile(for: 1), "")
    }

    func testResultLineShowsRecordAgainstOpponent() throws {
        let sa = store("t.r13a."), sb = store("t.r13b.")
        let a = RecordTransport(id: "p1", chat: "c", remotes: ["r-b"])
        let b = RecordTransport(id: "p2", chat: "c2", remotes: ["r-a"])
        try play(a, sa, b, sb)
        let urls = try play(a, sa, b, sb, seat0Wins: false)
        let mine = GameSession<R>.make(.open(urls.last!), descriptor: d, transport: a, store: sa)
        let line = try XCTUnwrap(mine.recordLine())
        XCTAssertEqual(line.record, WinLoss(wins: 1, losses: 1))
        XCTAssertEqual(line.opponentSeat, 1)
        // Before sending, the not-yet-counted final move is already included (same numbers after Send).
        let sc = store("t.r13c.")
        let fresh = RecordTransport(id: "p1", chat: "c", remotes: ["r-b"])
        var s = GameSession<R>.make(.new(), descriptor: d, transport: fresh, store: sc)
        let sd = store("t.r13d.")
        for move in 0..<7 {
            XCTAssertNotNil(s.submit(.init(c: move % 2 == 0 ? 0 : 1)))
            if move == 6 { break }
            let t = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in }))
            s.markDelivered()
            (move % 2 == 0 ? sc : sd).confirmSent(t.url)
            s = GameSession<R>.make(.open(t.url), descriptor: d, transport: move % 2 == 0 ? b : fresh, store: move % 2 == 0 ? sd : sc)
        }
        XCTAssertTrue(s.phase.isFinished)
        XCTAssertEqual(s.recordLine()?.record, WinLoss(wins: 1))
        XCTAssertEqual(sc.records.total, WinLoss(), "not counted until Send")
        s.markDelivered()
        XCTAssertEqual(s.recordLine()?.record, WinLoss(wins: 1))
        XCTAssertEqual(sc.records.total, WinLoss(wins: 1))
    }

    // MARK: Drawer + result card

    func testDrawerRivalrySubtitleKeepsRecord() throws {
        let long = PlayerProfile(avatar: AvatarParts(background: 3), name: "Alexandria Montgomer").wire
        let r = DrawerRivalry(faces: [long], name: PlayerProfile(wire: long).name, record: WinLoss(wins: 5, losses: 3), isGroup: false)
        XCTAssertEqual(r.subtitleText, "5–3 vs Alexandria Montgomer")
        let drawer = GameDrawerView(games: GameCatalog.visible)
        drawer.frame = CGRect(x: 0, y: 0, width: 375, height: 336)
        drawer.setRivalry(r)
        drawer.layoutIfNeeded()
        XCTAssertTrue(drawer.subtitleText?.hasPrefix("5–3") == true)
        let sub = try XCTUnwrap(allSubviews(of: drawer).compactMap { $0 as? UILabel }.first { $0.attributedText?.string.hasPrefix("5–3") == true })
        let frame = sub.convert(sub.bounds, to: drawer)
        let recordWidth = ("5–3 vs" as NSString).size(withAttributes: [.font: Theme.digits(12, .semibold)]).width
        XCTAssertGreaterThan(frame.width, recordWidth, "the numbers stay visible")
        XCTAssertLessThan(frame.maxX, drawer.toggle.convert(drawer.toggle.bounds, to: drawer).minX - 30, "clear of the face + toggle")
        // Group + empty + known-but-no-games variants.
        XCTAssertEqual(DrawerRivalry(faces: [], name: nil, record: WinLoss(wins: 7, losses: 4), isGroup: true).subtitleText, "7–4 in this chat")
        XCTAssertEqual(DrawerRivalry(faces: [long], name: "Dana", record: WinLoss(), isGroup: false).subtitleText, "Pick a game to play with Dana")
        drawer.setRivalry(nil)
        XCTAssertEqual(drawer.subtitleText, "Pick a game to play together")
    }

    func testDrawerRivalryFromBook() {
        let book = store("t.r14.").records
        XCTAssertNil(DrawerRivalry.make(book: book, chat: "c", remotes: ["r2"]), "first visit: plain header")
        book.notePlayers(players: ["me", "p2"], profiles: ["", danaProfile], local: "me", chat: "c", remotes: ["r2"],
                         senderRemote: "r2", senderPlayer: "p2", holdsSeat: true)
        XCTAssertEqual(DrawerRivalry.make(book: book, chat: "c", remotes: ["r2"])?.subtitleText, "Pick a game to play with Dana")
        book.record(.init(gameID: "g", matchID: "m1", outcome: .win, opponents: ["p2"], chat: "c"))
        let r = DrawerRivalry.make(book: book, chat: "c", remotes: ["r2"])
        XCTAssertEqual(r?.subtitleText, "1–0 vs Dana")
        XCTAssertEqual(r?.faces, [danaProfile])
        let g = DrawerRivalry.make(book: book, chat: "g", remotes: ["r2", "r3"])
        XCTAssertNil(g, "a different (group) chat with no history")
    }

    func testActionPanelFitsWithRecordEyebrow() {
        let panel = ActionPanel()
        let items = [ActionPanel.ScoreItem(name: "Alexandria Montgomer", score: "12", color: Theme.seatColor(0)),
                     ActionPanel.ScoreItem(name: "You", score: "11", color: Theme.seatColor(1))]
        panel.configure(title: "Alexandria Montgomer wins", subtitle: nil, style: .lose,
                        eyebrow: "12–11–3 vs Alexandria Montgomer", scores: items, primary: ("Rematch", {}), secondary: ("Close", {}))
        let width: CGFloat = 375 - 28
        let size = panel.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                 verticalFittingPriority: .fittingSizeLevel)
        let plain = ActionPanel()
        plain.configure(title: "Alexandria Montgomer wins", subtitle: nil, style: .lose, eyebrow: "Match over", scores: items,
                        primary: ("Rematch", {}), secondary: ("Close", {}))
        let plainSize = plain.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                      verticalFittingPriority: .fittingSizeLevel)
        XCTAssertEqual(size.height, plainSize.height, accuracy: 0.5, "the record replaces the eyebrow: the card doesn't grow")
        XCTAssertLessThan(size.height, 200)
    }

    func testRecordBookUsesSharedDefaults() {
        XCTAssertTrue(MatchStore.shared.records === RecordBook.shared)
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedDefaults.appGroup) == nil {
            XCTAssertFalse(SharedDefaults.isShared)
        }
        let posted = expectation(forNotification: RecordBook.didChange, object: RecordBook.shared)
        RecordBook.shared.reloadFromStore()
        wait(for: [posted], timeout: 1)
    }

    private func allSubviews(of v: UIView) -> [UIView] { v.subviews + v.subviews.flatMap { allSubviews(of: $0) } }
}

@MainActor final class RecordTransport: MatchTransport {
    let id: String
    var chat: String
    var remotes: [String]
    var sender: String?
    var counts = true
    var profile = ""
    init(id: String, chat: String, remotes: [String]) { self.id = id; self.chat = chat; self.remotes = remotes }
    var localPlayerID: String { id }
    var conversationKey: String { chat }
    var chatKey: String { chat }
    var remotePlayerIDs: [String] { remotes }
    var openedMessageSenderID: String? { sender }
    var countsRecords: Bool { counts }
    var localProfileCode: String { profile }
    var sendTitle: String { "Send" }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
