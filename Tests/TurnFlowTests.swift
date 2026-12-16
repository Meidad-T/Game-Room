import XCTest
@testable import GameRoomLab

/// Turn flow (replay-bug.md): own moves never replay, a missed send confirmation never causes a false
/// "Move rejected", the stale and forged-seat guards still hold, and closing mid-replay replays again.
@MainActor final class TurnFlowTests: XCTestCase {
    private typealias R = FourInARowRules
    private var d: GameDescriptor { FourInARowGame.descriptor }
    private let defaults = UserDefaults(suiteName: "gr-tests-flow")!

    private func store(_ name: String) -> MatchStore {
        let s = MatchStore(defaults: defaults, prefix: "flow.\(name).")
        s.reset()
        return s
    }

    private func turn(_ s: GameSession<R>, _ column: Int) throws -> URL {
        XCTAssertNotNil(s.submit(.init(c: column)), "move in column \(column)")
        return try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in })).url
    }

    /// Friend (seat 0) starts the match and sends M1 (confirmed on their phone).
    private func friendStarts(_ fs: MatchStore, _ friend: FlowTransport) throws -> URL {
        let s = GameSession<R>.make(.new(seed: MatchSeed(5)), descriptor: d, transport: friend, store: fs)
        let url = try turn(s, 3)
        s.markDelivered()
        fs.confirmSent(url)
        return url
    }

    private func open(_ url: URL, _ t: FlowTransport, _ st: MatchStore) -> GameSession<R> {
        GameSession<R>.make(.open(url), descriptor: d, transport: t, store: st)
    }

    func testOwnMessageReopenedWithoutConfirmDoesNotReplay() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        XCTAssertNil(a.problem)
        XCTAssertEqual(a.replayFrom, 0, "the friend's move replays")
        a.noteWatchedAll()
        let m2 = try turn(a, 4)
        a.markDelivered()   // Messages never called didStartSending
        let own = open(m2, me, ms)
        XCTAssertNil(own.problem)
        XCTAssertEqual(own.replayFrom, 2, "my own round never replays")

        // Even with a lagging watched count (a bubble sent by an older build), my own moves are skipped.
        let ms2 = store("m2")
        let b = open(m1, me, ms2)
        b.noteWatchedAll()
        let m2b = try turn(b, 4)          // an older build: no markDelivered bookkeeping, only the send confirmation
        ms2.confirmSent(m2b)
        XCTAssertEqual(ms2.watchedMoveCount(match: b.record.matchID), 1)
        XCTAssertEqual(open(m2b, me, ms2).replayFrom, 2, "never re-animates the local seat's own moves")

        // The match creator too: reopening their own first message doesn't replay it.
        let cs = store("c")
        let c = GameSession<R>.make(.new(), descriptor: d, transport: friend, store: cs)
        let first = try turn(c, 0)
        c.markDelivered()
        let reopen = open(first, friend, cs)
        XCTAssertNil(reopen.problem)
        XCTAssertEqual(reopen.replayFrom, 1)
    }

    func testFriendReplyAfterMissedConfirmIsNotRejected() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        a.noteWatchedAll()
        let m2 = try turn(a, 4)           // sent by an older build: known stayed at 1, the pending turn stayed
        let id = a.record.matchID
        XCTAssertEqual(ms.knownMoveCount(match: id), 1)
        XCTAssertNotNil(ms.pending(match: id))

        let b = open(m2, friend, fs)
        XCTAssertNil(b.problem)
        let m3 = try turn(b, 3)
        b.markDelivered()

        let c = open(m3, me, ms)
        XCTAssertNil(c.problem, "used to be a false \"Move rejected\" (forgedSeat)")
        XCTAssertEqual(c.replayFrom, 2, "only the friend's new move replays")
        XCTAssertNil(ms.pending(match: id), "the friend got my turn: the lock is released")
        XCTAssertEqual(ms.knownMoveCount(match: id), 3)
    }

    func testForgedMovesForMySeatAreStillRejected() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        a.noteWatchedAll()
        _ = try turn(a, 4)
        a.markDelivered()                 // known = 2 now; the pending turn waits for the send confirmation
        let id = a.record.matchID

        // The friend rewrites MY move (column 4 -> 0) and replies: the plain check only looks after `known`
        // (index 2), the pending comparison catches it.
        var rec = a.record
        rec.moves[1] = SeatedMove(seat: 1, move: .init(c: 0))
        rec.moves.append(SeatedMove(seat: 0, move: .init(c: 3)))
        let forged = try MatchCodec.encode(rec, finalState: try MatchEngine.replay(rec).last!, senderID: "friend")
        XCTAssertEqual(open(forged, me, ms).problem, .error(.forgedSeat))
        XCTAssertNotNil(ms.pending(match: id), "a rejected message never releases the lock")

        // A brand-new move for my seat in someone else's message is still rejected (no pending involved).
        ms.confirmSent(try XCTUnwrap(URL(string: try XCTUnwrap(ms.pending(match: id)).url)))
        XCTAssertNil(ms.pending(match: id))
        var rec2 = a.record
        rec2.moves += [SeatedMove(seat: 0, move: .init(c: 3)), SeatedMove(seat: 1, move: .init(c: 6)),
                       SeatedMove(seat: 0, move: .init(c: 3))]
        let forged2 = try MatchCodec.encode(rec2, finalState: try MatchEngine.replay(rec2).last!, senderID: "friend")
        XCTAssertEqual(open(forged2, me, ms).problem, .error(.forgedSeat))
    }

    func testStaleGuardAndUnsentLockStillWork() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        a.noteWatchedAll()
        let m2 = try turn(a, 4)
        a.markDelivered()
        // Reopening the friend's message before my send is confirmed resumes my unsent turn (no redo).
        let again = open(m1, me, ms)
        XCTAssertNil(again.problem)
        XCTAssertEqual(again.moveCount, 2)
        XCTAssertTrue(again.hasUnsentMoves)
        ms.confirmSent(m2)
        XCTAssertEqual(open(m1, me, ms).problem, .stale, "older bubble after the send")

        let b = open(m2, friend, fs)
        let m3 = try turn(b, 3)
        b.markDelivered()
        XCTAssertNil(open(m3, me, ms).problem)
        XCTAssertEqual(open(m2, me, ms).problem, .stale)
        XCTAssertEqual(open(m1, me, ms).problem, .stale)
    }

    func testResumedUnsentTurnDoesNotMarkItsOwnMovesWatched() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        a.noteWatchedAll()
        _ = try turn(a, 4)                // played, never staged
        let id = a.record.matchID
        let again = open(m1, me, ms)      // the friend's bubble restores the unsent turn
        XCTAssertTrue(again.hasUnsentMoves)
        again.noteWatchedAll()
        XCTAssertEqual(ms.watchedMoveCount(match: id), 1, "unsent moves aren't in the chat: m1 stays the latest bubble")
    }

    func testForgedPacketSenderNamingMeIsCaughtWhenMessagesSaysFriend() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let a = open(m1, me, ms)
        let m2 = try turn(a, 4)
        a.markDelivered()
        ms.confirmSent(m2)
        let b = open(m2, friend, fs)
        _ = try turn(b, 3)
        // A modified friend client adds a move for MY seat and signs the packet with my player id as its sender.
        var forged = b.record
        forged.moves.append(.init(seat: 1, move: .init(c: 5)))
        let url = try MatchCodec.encode(forged, finalState: try MatchEngine.replay(forged).last!, senderID: "me")
        me.sender = "r-friend"            // Messages' (unforgeable) sender: the friend
        XCTAssertEqual(open(url, me, ms).problem, .error(.forgedSeat))
    }

    func testClosingMidReplayReplaysAgain() throws {
        let fs = store("f"), ms = store("m")
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let m1 = try friendStarts(fs, friend)
        let id = try XCTUnwrap(MatchPacket.peek(m1)).matchID
        XCTAssertEqual(open(m1, me, ms).replayFrom, 0)
        // Closed before the replay finished: watched didn't move, so it replays again (known did move).
        XCTAssertEqual(ms.knownMoveCount(match: id), 1)
        XCTAssertEqual(ms.watchedMoveCount(match: id), 0)
        let second = open(m1, me, ms)
        XCTAssertNil(second.problem)
        XCTAssertEqual(second.replayFrom, 0)
        second.noteWatchedAll()
        XCTAssertEqual(open(m1, me, ms).replayFrom, 1, "watched: nothing left to replay")
    }

    func testWatchedFallsBackToKnownForOlderMatches() {
        let st = store("legacy")
        st.noteSeen(match: "old", moveCount: 4)
        XCTAssertEqual(st.watchedMoveCount(match: "old"), 4, "matches tracked before watched counts existed")
        st.noteWatched(match: "old", moveCount: 4)
        st.noteSeen(match: "old", moveCount: 6)
        XCTAssertEqual(st.watchedMoveCount(match: "old"), 4, "pinned: no longer follows known")
        st.noteWatched(match: "old", moveCount: 3)
        XCTAssertEqual(st.watchedMoveCount(match: "old"), 4, "never goes down")
        st.noteWatched(match: "old", moveCount: 6)
        XCTAssertEqual(st.watchedMoveCount(match: "old"), 6)
    }
}

@MainActor final class FlowTransport: MatchTransport {
    let id: String
    var profile: String
    var sender: String?
    init(id: String, profile: String = "") { self.id = id; self.profile = profile }
    var localPlayerID: String { id }
    var conversationKey: String { "c-flow" }
    var openedMessageSenderID: String? { sender }
    var sendTitle: String { "Send" }
    var localProfileCode: String { profile }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
