import XCTest
@testable import GameRoomLab

/// Live, spoiler-free message bubbles: the decision table, "unwatched never reveals", the shared template and
/// summary text, the watched flip, the summary cache and the capability gate.
final class LiveBubbleTests: XCTestCase {
    private func summary(players: [String] = ["me", "dana"], n: Int = 6, last: Seat? = 1, active: Seat? = 0,
                         result: MatchResult? = nil, scores: [String] = ["3", "2"], status: String? = "Round 3",
                         sender: String? = "dana", lastIndex: [Int] = [4, 5], game: String = "four-in-a-row") -> LiveBubbleSummary {
        LiveBubbleSummary(gameID: game, matchID: "m-live", tag: "tag-\(n)", moveCount: n, players: players,
                          profiles: [PlayerProfile(avatar: AvatarParts(background: 2, hair: 3), name: "Sam").wire,
                                     PlayerProfile(avatar: AvatarParts(background: 5, body: 1), name: "Dana").wire],
                          senderID: sender, senderCapability: 1, lastMover: last, lastMoveIndex: lastIndex,
                          activeSeat: active, result: result, scores: scores, status: status)
    }

    // MARK: Decision table

    func testDecisionTable() {
        struct Row { var name: String; var s: LiveBubbleSummary?; var problem: LiveBubbleProblem? = nil
                     var local = "me"; var watched = 0; var known = 0; var sentByMe = false; var expect: LiveBubbleState }
        let open = summary(players: ["dana", ""], n: 1, last: 0, active: 1, lastIndex: [0, -1])
        let rows: [Row] = [
            Row(name: "unknown game", s: nil, problem: .unknownGame, expect: .problem(.unknownGame)),
            Row(name: "needs update", s: summary(), problem: .needsUpdate, expect: .problem(.needsUpdate)),
            Row(name: "unverifiable", s: summary(), problem: .unverifiable, expect: .problem(.unverifiable)),
            Row(name: "loading", s: nil, expect: .loading),
            Row(name: "unwatched finished", s: summary(active: nil, result: .win(1)), watched: 4, known: 6, expect: .unwatchedFinished),
            Row(name: "challenge (open seat)", s: open, expect: .challenge),
            Row(name: "unwatched (opened, replay not finished)", s: summary(), watched: 4, known: 6, expect: .unwatched),
            Row(name: "unwatched (never opened)", s: summary(), watched: 5, known: 5, expect: .unwatched),
            Row(name: "own message is always watched", s: summary(last: 0, active: 1, sender: "me"), watched: 2, known: 4,
                sentByMe: true, expect: .waiting),
            Row(name: "earlier (known newer)", s: summary(n: 4), watched: 4, known: 6, expect: .earlier),
            Row(name: "earlier (watched newer)", s: summary(n: 4), watched: 6, known: 6, sentByMe: true, expect: .earlier),
            Row(name: "draw", s: summary(active: nil, result: .draw), watched: 6, known: 6, expect: .draw),
            Row(name: "finished spectator", s: summary(active: nil, result: .win(0)), local: "x", watched: 6, known: 6,
                expect: .finishedSpectator),
            Row(name: "won", s: summary(last: 0, active: nil, result: .win(0)), watched: 6, known: 6, sentByMe: true, expect: .won),
            Row(name: "won (friend's final, watched)", s: summary(active: nil, result: .win(0)), watched: 6, known: 6, expect: .won),
            Row(name: "lost", s: summary(active: nil, result: .win(1)), watched: 6, known: 6, expect: .lost),
            Row(name: "spectating", s: summary(), local: "x", watched: 6, known: 6, expect: .spectating),
            Row(name: "your turn", s: summary(), watched: 6, known: 6, expect: .yourTurn),
            Row(name: "your turn (claimed open seat, watched)", s: open, watched: 1, known: 1, expect: .yourTurn),
            Row(name: "waiting", s: summary(last: 0, active: 1), watched: 6, known: 6, expect: .waiting),
            Row(name: "forged: new move for my seat after known", s: summary(sender: "dana", lastIndex: [5, 4]), watched: 3,
                known: 3, expect: .problem(.unverifiable)),
            Row(name: "own message never flagged as forged", s: summary(sender: "me", lastIndex: [5, 4]), watched: 3,
                known: 3, sentByMe: true, expect: .yourTurn),
        ]
        for r in rows {
            let got = LiveBubbleState.resolve(r.s, problem: r.problem, localPlayerID: r.local, watchedCount: r.watched,
                                              knownCount: r.known, sentByMe: r.sentByMe)
            XCTAssertEqual(got, r.expect, r.name)
        }
        // Lab fixtures resolve to the state they are named after (the gallery reviews the real table).
        for g in GameCatalog.all.prefix(1) {
            for state in LiveBubbleState.gallery {
                let f = LabLiveBubbleGallery.fixture(state, game: g)
                XCTAssertEqual(LiveBubbleState.resolve(f.summary, problem: f.problem, localPlayerID: f.local,
                                                       watchedCount: f.watched, knownCount: f.known, sentByMe: f.sentByMe),
                               state, "Lab fixture \(state)")
            }
        }
    }

    // MARK: Spoilers

    /// Unwatched (and other score-less) states never show a score, status, glyph or result — for every game.
    func testUnwatchedNeverRevealsScoreOrResult() {
        let secrets = ["7301", "4196", "STATUS-QX"]   // unique (game names contain digits: "8 Ball")
        let outcome = ["You win", "You lost", " wins", "Draw", "Final", "Your turn"]
        for game in GameCatalog.all {
            let d = game.descriptor
            let cases: [(LiveBubbleState, LiveBubbleSummary?, LiveBubbleProblem?, Int, Int)] = [
                (.unwatched, summary(scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), nil, 4, 6),
                (.unwatchedFinished, summary(active: nil, result: .win(0), scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), nil, 4, 6),
                (.unwatchedFinished, summary(active: nil, result: .win(1), scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), nil, 0, 0),
                (.challenge, summary(players: ["dana", ""], n: 1, last: 0, active: 1, scores: ["7301", "4196"],
                                     status: "STATUS-QX", lastIndex: [0, -1], game: d.id), nil, 0, 0),
                (.earlier, summary(n: 4, active: nil, result: .win(1), scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), nil, 6, 6),
                (.loading, nil, nil, 0, 0),
                (.problem(.needsUpdate), summary(scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), .needsUpdate, 0, 0),
                (.problem(.unverifiable), summary(scores: ["7301", "4196"], status: "STATUS-QX", game: d.id), .unverifiable, 0, 0),
            ]
            for (expect, s, problem, watched, known) in cases {
                let state = LiveBubbleState.resolve(s, problem: problem, localPlayerID: "me", watchedCount: watched,
                                                    knownCount: known, sentByMe: false)
                XCTAssertEqual(state, expect, "\(d.id)")
                XCTAssertFalse(state.showsScore)
                XCTAssertFalse(state.revealsResult)
                let m = LiveBubbleModel.make(state, summary: s, gameName: d.name, gameID: d.id, localPlayerID: "me",
                                             localProfile: "", sentByMe: false)
                XCTAssertNil(m.scoreRows, "\(d.id) \(state)")
                XCTAssertEqual(m.glyph, .none, "\(d.id) \(state)")
                for text in m.allText + [m.accessibilityText] {
                    for secret in secrets + outcome {
                        XCTAssertFalse(text.contains(secret), "\(d.id) \(state): \"\(text)\" reveals \"\(secret)\"")
                    }
                }
            }
            // Watched states do show them (sanity: the fixture can leak if a state forgets the gate).
            let won = LiveBubbleModel.make(.won, summary: summary(active: nil, result: .win(0), scores: ["7301", "4196"], game: d.id),
                                           gameName: d.name, gameID: d.id, localPlayerID: "me", localProfile: "", sentByMe: false)
            XCTAssertEqual(won.glyph, .crown)
            XCTAssertEqual(won.headline, "You win")
            XCTAssertEqual(won.scoreRows?.map(\.score), ["7301", "4196"])
            let lost = LiveBubbleModel.make(.lost, summary: summary(active: nil, result: .win(1), game: d.id),
                                            gameName: d.name, gameID: d.id, localPlayerID: "me", localProfile: "", sentByMe: false)
            XCTAssertEqual(lost.glyph, .cross)
            XCTAssertEqual(lost.headline, "You lost")
        }
    }

    /// The template (alternate layout), summaryText and accessibilityLabel are the same for every viewer: no score,
    /// status, detail or winner — from a real finished match.
    @MainActor func testAlternateAndSummaryAreSpoilerFree() throws {
        typealias R = FourInARowRules
        let d = FourInARowGame.descriptor
        let st0 = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.alt0."), st1 = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.alt1.")
        st0.reset(); st1.reset()
        let ana = FlowTransport(id: "ana", profile: PlayerProfile(avatar: nil, name: "Ana").wire)
        let ben = FlowTransport(id: "ben", profile: PlayerProfile(avatar: nil, name: "Ben").wire)
        var s = GameSession<R>.make(.new(seed: MatchSeed(3)), descriptor: d, transport: ana, store: st0)
        var turns: [OutgoingTurn] = []
        // Ana plays column 0 four times, Ben column 1: Ana wins on move 7.
        for i in 0..<7 {
            let (t, st) = i % 2 == 0 ? (ana, st0) : (ben, st1)
            if i > 0 { s = GameSession<R>.make(.open(turns.last!.url), descriptor: d, transport: t, store: st) }
            XCTAssertNil(s.problem)
            XCTAssertNotNil(s.submit(.init(c: i % 2)))
            let turn = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in }))
            s.markDelivered()
            turns.append(turn)
        }
        XCTAssertTrue(turns.last!.isFinished)
        let board = R.scoreboard(of: s.current)
        let forbidden = board.lines.map(\.score).filter { !$0.isEmpty } + [board.status ?? "", "Ana wins", "Final", "Rematch",
                                                                            "–", "win", "lost"]
        for t in turns {
            let b = t.bubble
            let texts = [b.caption, b.subcaption ?? "", b.trailingCaption ?? "", b.summary, b.accessibilityLabel ?? ""]
            XCTAssertEqual(b.caption, d.name)
            XCTAssertEqual(b.summary, "Played Four in a Row")
            XCTAssertNil(b.trailingCaption)
            XCTAssertNotNil(b.image)
            for text in texts {
                for f in forbidden where !f.isEmpty {
                    XCTAssertFalse(text.contains(f), "\"\(text)\" reveals \"\(f)\"")
                }
            }
        }
        XCTAssertEqual(turns[0].bubble.subcaption, "Ana played · Tap to watch")
        XCTAssertEqual(turns[1].bubble.subcaption, "Ben played · Tap to watch")
        XCTAssertEqual(turns.last!.bubble.subcaption, "Match over · Tap to see who won")
        for text in [turns.last!.bubble.subcaption ?? "", turns.last!.bubble.accessibilityLabel ?? ""] {
            XCTAssertFalse(text.contains("Ana") || text.contains("Ben"), "the final bubble names nobody: \(text)")
        }
        // Every game: the template never depends on the match beyond "finished".
        for g in GameCatalog.all {
            for finished in [false, true] {
                let c = BubbleRenderer.alternate(descriptor: g.descriptor, finished: finished, senderName: nil, iconDrawer: { _, _ in })
                XCTAssertEqual(c.summary, "Played \(g.descriptor.name)")
                XCTAssertEqual(c.subcaption, finished ? "Match over · Tap to see who won" : "New turn · Tap to watch")
                XCTAssertEqual(c.accessibilityLabel, "\(g.descriptor.name), \(c.subcaption!)")
            }
        }
    }

    // MARK: Watched flip

    @MainActor func testOpeningAndWatchingFlipsTheBubble() throws {
        typealias R = FourInARowRules
        let d = FourInARowGame.descriptor
        let fs = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.f."), ms = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.m.")
        fs.reset(); ms.reset()
        let friend = FlowTransport(id: "friend"), me = FlowTransport(id: "me")
        let s = GameSession<R>.make(.new(seed: MatchSeed(8)), descriptor: d, transport: friend, store: fs)
        XCTAssertNotNil(s.submit(.init(c: 2)))
        let url = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in })).url
        s.markDelivered()
        let game = try XCTUnwrap(GameCatalog.game(id: d.id))
        let summary = try game.liveSummary(for: url)
        let id = summary.matchID
        func state() -> LiveBubbleState {
            LiveBubbleState.resolve(summary, problem: nil, localPlayerID: "me", watchedCount: ms.watchedMoveCount(match: id),
                                    knownCount: ms.knownMoveCount(match: id), sentByMe: false)
        }
        XCTAssertEqual(state(), .challenge)
        let opened = GameSession<R>.make(.open(url), descriptor: d, transport: me, store: ms)
        XCTAssertEqual(state(), .challenge, "opened but the replay hasn't finished: still no spoilers")
        let flipped = expectation(forNotification: MatchStore.didChange, object: ms) { n in
            (n.userInfo?["match"] as? String) == id && ms.watchedMoveCount(match: id) == 1
        }
        opened.noteWatchedAll()
        wait(for: [flipped], timeout: 1)
        XCTAssertEqual(state(), .yourTurn)
        // The sender's own bubble shows "waiting" right away (watched live).
        XCTAssertEqual(LiveBubbleState.resolve(summary, problem: nil, localPlayerID: "friend",
                                               watchedCount: fs.watchedMoveCount(match: id),
                                               knownCount: fs.knownMoveCount(match: id), sentByMe: true), .waiting)
    }

    // MARK: Summary cache

    /// The transcript's verified decode equals the summary the sender cached, for every game; the receiver's open
    /// caches the same one (so most bubbles never replay in the transcript).
    @MainActor func testDecodedSummaryEqualsSendersCachedOne() throws {
        try roundTrip(FourInARowGame.self)
        try roundTrip(HoopsGame.self)
        try roundTrip(DartsGame.self)
        try roundTrip(CupPongGame.self)
        try roundTrip(EightBallGame.self)
        try roundTrip(ColorContestGame.self)
    }

    @MainActor private func roundTrip<P: GamePlugin>(_ p: P.Type) throws {
        let id = P.descriptor.id
        let a = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.rt.a."), b = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.rt.b.")
        a.reset(); b.reset()
        let me = FlowTransport(id: "a", profile: PlayerProfile(avatar: AvatarParts(background: 3, hair: 2), name: "Ana").wire)
        let s = GameSession<P.Rules>.make(.new(seed: MatchSeed(21)), descriptor: P.descriptor, transport: me, store: a)
        var n = 0
        while s.isLocalTurn, n < 40, let m = s.botMove() { XCTAssertNotNil(s.submit(m), id); n += 1 }
        XCTAssertGreaterThan(n, 0, id)
        let turn = try XCTUnwrap(s.outgoingTurn(names: [], iconDrawer: { _, _ in }), id)
        let tag = try XCTUnwrap(MatchPacket.tag(in: turn.url))
        let cached = try XCTUnwrap(a.bubbleSummary(tag: tag), id)
        XCTAssertEqual(turn.summary, cached, id)
        XCTAssertEqual(cached.senderCapability, LiveBubbles.capability)
        XCTAssertEqual(cached.moveCount, n)
        let game = try XCTUnwrap(GameCatalog.game(id: id))
        XCTAssertEqual(try game.liveSummary(for: turn.url), cached, "\(id): decoded summary differs from the sender's")
        let other = GameSession<P.Rules>.make(.open(turn.url), descriptor: P.descriptor, transport: FlowTransport(id: "b"), store: b)
        XCTAssertNil(other.problem, id)
        XCTAssertEqual(b.bubbleSummary(tag: tag), cached, id)
        XCTAssertEqual(b.peerCapability(match: cached.matchID), LiveBubbles.capability)
    }

    func testBubbleCacheRoundTripAndPrune() {
        let st = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.cache.")
        st.reset()
        let s = summary()
        let posted = expectation(forNotification: MatchStore.didChange, object: st) { ($0.userInfo?["match"] as? String) == "m-live" }
        st.saveBubbleSummary(s)
        wait(for: [posted], timeout: 1)
        XCTAssertEqual(st.bubbleSummary(tag: s.tag), s)
        XCTAssertNil(st.bubbleSummary(tag: "nope"))
        for i in 0..<(MatchStore.maxBubbleSummaries + 5) {
            var x = s
            x.tag = "t\(i)"
            st.saveBubbleSummary(x)
        }
        XCTAssertNil(st.bubbleSummary(tag: s.tag), "oldest dropped")
        XCTAssertNil(st.bubbleSummary(tag: "t4"))
        XCTAssertNotNil(st.bubbleSummary(tag: "t5"))
        XCTAssertNotNil(st.bubbleSummary(tag: "t\(MatchStore.maxBubbleSummaries + 4)"))
        // Watched counts and capabilities are pruned with the other per-match keys.
        st.noteWatched(match: "old", moveCount: 3)
        st.notePeerCapability(match: "old", 1)
        XCTAssertEqual(st.watchedMoveCount(match: "old"), 3)
        XCTAssertEqual(st.peerCapability(match: "old"), 1)
        for i in 0..<401 { st.noteSeen(match: "m\(i)", moveCount: 1) }
        XCTAssertNil(st.storedWatchedCount(match: "old"))
        XCTAssertEqual(st.peerCapability(match: "old"), 0)
    }

    // MARK: Capability gate

    @MainActor func testCapabilityGate() throws {
        typealias R = FourInARowRules
        let d = FourInARowGame.descriptor
        let st = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.cap.")
        st.reset()
        let rec = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "m-cap", seed: MatchSeed(4),
                                 players: ["friend", ""], options: [:], moves: [.init(seat: 0, move: .init(c: 3))])
        let final = try MatchEngine.replay(rec).last!
        // An older friend's packet (no "c") opens fine and never unlocks live bubbles.
        let legacy = #"{"b":"friend","f":1,"g":"four-in-a-row","h":"\#(MatchEngine.fingerprintHash(R.self, final))","i":"m-cap","m":[{"m":{"c":3},"s":0}],"p":["friend",""],"r":\#(d.rulesVersion),"s":"4"}"#
        let old = MatchPacket.makeURL(gameID: d.id, json: Data(legacy.utf8))
        XCTAssertEqual(try MatchCodec.decode(try MatchPacket.open(old), as: R.self, descriptor: d).info.senderCapability, 0)
        let me = FlowTransport(id: "me")
        XCTAssertNil(GameSession<R>.make(.open(old), descriptor: d, transport: me, store: st).problem)
        XCTAssertEqual(st.peerCapability(match: "m-cap"), 0)
        XCTAssertFalse(LiveBubbles.usesLiveLayout(peerCapability: st.peerCapability(match: "m-cap"), remoteCount: 1, enabled: true),
                       "first message / older friend => template")

        // A current friend's packet carries c = 1: replies may go live (if the build flag and the switch allow).
        let url = try MatchCodec.encode(rec, finalState: final, senderID: "friend")
        let json = try MatchPacket.open(url).json
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(obj["c"] as? Int, LiveBubbles.capability)
        XCTAssertNil(GameSession<R>.make(.open(url), descriptor: d, transport: me, store: st).problem)
        XCTAssertEqual(st.peerCapability(match: "m-cap"), 1)
        XCTAssertTrue(LiveBubbles.usesLiveLayout(peerCapability: 1, remoteCount: 1, enabled: true, buildFlag: true))
        XCTAssertFalse(LiveBubbles.usesLiveLayout(peerCapability: 1, remoteCount: 1, enabled: false, buildFlag: true), "user switch off")
        XCTAssertFalse(LiveBubbles.usesLiveLayout(peerCapability: 1, remoteCount: 1, enabled: true, buildFlag: false), "AppConfig off")
        XCTAssertFalse(LiveBubbles.usesLiveLayout(peerCapability: 1, remoteCount: 2, enabled: true, buildFlag: true),
                       "group chat: other members may run an older build")
        XCTAssertFalse(LiveBubbles.usesLiveLayout(peerCapability: 1, remoteCount: 0, enabled: true, buildFlag: true))
        // My own packets never count as the friend's capability.
        let st2 = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-live")!, prefix: "live.cap2.")
        st2.reset()
        _ = GameSession<R>.make(.open(url), descriptor: d, transport: FlowTransport(id: "friend"), store: st2)
        XCTAssertEqual(st2.peerCapability(match: "m-cap"), 0)

        // Older apps ignore "c" (JSONDecoder skips unknown keys); it is not part of replay or the fingerprint.
        struct OldWire: Decodable { var f: Int; var g: String; var i: String; var p: [String]; var h: String }
        XCTAssertEqual(try JSONDecoder().decode(OldWire.self, from: json).i, "m-cap")
        var stripped = obj
        stripped["c"] = nil
        let strippedURL = MatchPacket.makeURL(gameID: d.id, json: try JSONSerialization.data(withJSONObject: stripped))
        let a = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: d)
        let b = try MatchCodec.decode(try MatchPacket.open(strippedURL), as: R.self, descriptor: d)
        XCTAssertEqual(a.states, b.states)
        XCTAssertEqual(a.record, b.record)
        XCTAssertEqual(MatchPacket.peekDetails(url)?.capability, 1)
        XCTAssertEqual(MatchPacket.peekDetails(strippedURL)?.capability, 0)
    }

    func testSettingDefaultsOn() {
        let saved = SharedDefaults.store.object(forKey: LiveBubbles.settingKey)
        defer { SharedDefaults.store.set(saved, forKey: LiveBubbles.settingKey) }
        SharedDefaults.store.removeObject(forKey: LiveBubbles.settingKey)
        XCTAssertTrue(LiveBubbleSettings.isEnabled)
        LiveBubbleSettings.isEnabled = false
        XCTAssertEqual(SharedDefaults.store.object(forKey: "gr.liveBubbles") as? Bool, false)
        XCTAssertFalse(LiveBubbleSettings.isEnabled)
        XCTAssertTrue(AppConfig.liveBubbles)
    }

    // MARK: Rendering

    func testFittingSizeIsFixed3by2() {
        XCTAssertEqual(LiveBubbleRenderer.fittingSize(CGSize(width: 393, height: 1000)), CGSize(width: 300, height: 200))
        XCTAssertEqual(LiveBubbleRenderer.fittingSize(CGSize(width: 240, height: 1000)), CGSize(width: 240, height: 160))
        XCTAssertEqual(LiveBubbleRenderer.fittingSize(CGSize(width: 300, height: 150)), CGSize(width: 225, height: 150))
        let s = LiveBubbleRenderer.fittingSize(CGSize(width: 271, height: 999))
        XCTAssertLessThanOrEqual(s.width, 271)
    }

    /// Every state renders at the one fixed size in both looks; contact sheet -> re/shots/live_bubbles_test.png.
    @MainActor func testLiveBubbleRendersAllStatesBothLooks() throws {
        let game = try XCTUnwrap(GameCatalog.game(id: "hoops") ?? GameCatalog.all.first)
        var images: [[UIImage]] = [[], []]
        for (col, mode) in [ThemeMode.dusk, .daylight].enumerated() {
            Theme.withMode(mode) {
                for state in LiveBubbleState.gallery {
                    let f = LabLiveBubbleGallery.fixture(state, game: game)
                    let m = LiveBubbleModel.make(state, summary: f.summary, gameName: game.descriptor.name, gameID: game.id,
                                                 localPlayerID: f.local, localProfile: LabLiveBubbleGallery.myProfile,
                                                 sentByMe: f.sentByMe)
                    XCTAssertEqual(m.scoreRows != nil, state.showsScore && f.summary != nil, "\(state)")
                    let img = LiveBubbleRenderer.image(m, scale: 2, iconDrawer: { game.drawIcon(in: $0, rect: $1) },
                                                       accent: game.descriptor.accent)
                    XCTAssertEqual(img.size, LiveBubbleRenderer.size, "\(state) \(mode)")
                    images[col].append(img)
                }
            }
        }
        // The view: accessibility from the model, crown overlay for a win.
        let v = LiveBubbleView(frame: CGRect(x: 0, y: 0, width: 240, height: 160))
        let f = LabLiveBubbleGallery.fixture(.won, game: game)
        let m = LiveBubbleModel.make(.won, summary: f.summary, gameName: game.descriptor.name, gameID: game.id,
                                     localPlayerID: f.local, localProfile: "", sentByMe: true)
        v.configure(m, game: game, animated: false, celebrateTag: nil)
        XCTAssertEqual(v.accessibilityLabel, m.accessibilityText)
        XCTAssertTrue(m.accessibilityText.contains("You win"))

        let cell = LiveBubbleRenderer.size, gap: CGFloat = 14
        let rows = LiveBubbleState.gallery.count
        let sheet = GameArt.image(size: CGSize(width: cell.width * 2 + gap * 3, height: (cell.height + gap) * CGFloat(rows) + gap),
                                  scale: 1.5) { ctx, rect in
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: rect.width / 2, height: rect.height))
            ctx.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
            ctx.fill(CGRect(x: rect.width / 2, y: 0, width: rect.width / 2, height: rect.height))
            for col in 0..<2 {
                for (i, img) in images[col].enumerated() {
                    let o = CGPoint(x: gap + CGFloat(col) * (cell.width + gap), y: gap + CGFloat(i) * (cell.height + gap))
                    UIBezierPath(roundedRect: CGRect(origin: o, size: cell), cornerRadius: 18).addClip()
                    img.draw(in: CGRect(origin: o, size: cell))
                    ctx.resetClip()
                }
            }
        }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("re/shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? sheet.jpegData(compressionQuality: 0.85)?.write(to: dir.appendingPathComponent("live_bubbles_test.jpg"))
    }
}
