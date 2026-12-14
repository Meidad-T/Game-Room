import XCTest
@testable import GameRoomLab

/// Contract tests that run for EVERY game automatically — a new game gets tested the moment its
/// plugin is compiled in. If one of these fails for your game, the message says what to fix.
final class GameContractTests: XCTestCase {
    func testCatalogDiscoversGames() {
        XCTAssertTrue(GameCatalog.problems.isEmpty, GameCatalog.problems.joined(separator: "\n"))
        XCTAssertFalse(GameCatalog.all.isEmpty, "No GamePlugin classes were discovered")
        XCTAssertNotNil(GameCatalog.game(id: "four-in-a-row"))
        print("GAMEROOM-CATALOG:", GameCatalog.all.map(\.id))
    }

    func testEveryGameHonorsTheContract() {
        for game in GameCatalog.all {
            let report = game.selfTest()
            print("GAMEROOM-SELFTEST:", report)
            XCTAssertTrue(report.passed, "\(report)")
            XCTAssertEqual(report.matchesPlayed, SelfTestConfig().matches)
            XCTAssertLessThan(report.longestURL, SelfTestConfig().maxURLLength,
                              "\(game.id): a full match doesn't fit comfortably in one message URL")
        }
    }
}

final class CoreTests: XCTestCase {
    func testSeededRandomIsStable() {
        var a = SeededRandom(raw: 42), b = SeededRandom(raw: 42)
        for _ in 0..<1000 { XCTAssertEqual(a.next(), b.next()) }
        var c = SeededRandom(raw: 42, stream: 1)
        var d = SeededRandom(raw: 42)
        XCTAssertNotEqual(d.unit(), c.unit())
        // Golden values: if these change, every match ever sent would replay differently.
        var g = SeededRandom(raw: 1)
        XCTAssertEqual([g.next(), g.next()], SeededRandom.golden)
        var h = SeededRandom(seed: MatchSeed(0xC0FFEE), stream: 7)
        XCTAssertEqual(h.int(1000), 623)
        XCTAssertEqual(h.unit(), 0.1544949589230521)
    }

    func testDetMathAccuracy() {
        for i in -2000...2000 {
            let x = Double(i) * 0.0123
            XCTAssertEqual(DetMath.sin(x), Foundation.sin(x), accuracy: 1e-12)
            XCTAssertEqual(DetMath.cos(x), Foundation.cos(x), accuracy: 1e-12)
            XCTAssertEqual(DetMath.atan(x), Foundation.atan(x), accuracy: 1e-12)
            XCTAssertEqual(DetMath.atan2(x, 1.3 - x), Foundation.atan2(x, 1.3 - x), accuracy: 1e-12)
        }
    }

    func testPacketSignatureAndCompression() throws {
        let json = Data(#"{"hello":"world","n":[1,2,3,4,5,6,7,8,9,10]}"#.utf8)
        let url = MatchPacket.makeURL(gameID: "four-in-a-row", json: json)
        XCTAssertEqual(try MatchPacket.open(url).json, json)
        // Changing the game id invalidates the signature.
        let swapped = URL(string: url.absoluteString.replacingOccurrences(of: "g=four-in-a-row", with: "g=hoops"))!
        XCTAssertThrowsError(try MatchPacket.open(swapped)) { XCTAssertEqual($0 as? MatchError, .badSignature) }
    }

    func testForgedOutcomeIsRejected() throws {
        // A hacked client claims a different result: fingerprint check must catch it.
        typealias R = FourInARowRules
        let d = FourInARowGame.descriptor
        var record = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "m", seed: MatchSeed(7),
                                    players: ["a", "b"], options: [:], moves: [])
        record.moves = [.init(seat: 0, move: .init(c: 3)), .init(seat: 1, move: .init(c: 3))]
        let states = try MatchEngine.replay(record)
        var fake = states.last!
        fake.result = .win(0)
        let url = try MatchCodec.encode(record, finalState: fake, senderID: "a")
        XCTAssertThrowsError(try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: d)) {
            XCTAssertEqual($0 as? MatchError, .fingerprintMismatch)
        }
        // Two moves in a row by the same seat must be rejected.
        record.moves[1].s = 0
        XCTAssertThrowsError(try MatchEngine.replay(record))
    }

    func testCommitment() {
        let secret = Data("ships:A1,A2,A3".utf8)
        let (c, salt) = Commitment.make(secret: secret)
        XCTAssertTrue(c.verify(secret: secret, salt: salt))
        XCTAssertFalse(c.verify(secret: Data("ships:B1".utf8), salt: salt))
    }

    func testPendingTurnBlocksReroll() {
        let store = MatchStore(defaults: UserDefaults(suiteName: "gr-tests")!, prefix: "t.")
        store.reset()
        store.savePending(.init(matchID: "m1", gameID: "hoops", conversation: "c", baseCount: 0, url: "x", savedAt: Date()))
        XCTAssertEqual(store.unsentTurn(game: "hoops", conversation: "c")?.matchID, "m1")
        XCTAssertNil(store.unsentTurn(game: "hoops", conversation: "other"))
        store.clearPending(match: "m1")
        XCTAssertNil(store.unsentTurn(game: "hoops", conversation: "c"))
    }
}

/// The message bubble is what people see in the chat (even without the app): render it for every game.
final class BubbleArtTests: XCTestCase {
    @MainActor func testBubbleRendersForEveryGame() throws {
        var images: [UIImage] = []
        for game in GameCatalog.all {
            for finished in [false, true] {
                let board = Scoreboard(lines: [.init(score: finished ? "4" : "2"), .init(score: finished ? "3" : "1")],
                                       status: finished ? nil : "Round 2")
                let c = BubbleRenderer.content(descriptor: game.descriptor, board: board,
                                               phase: finished ? .finished(.win(0)) : .turn(1),
                                               iconDrawer: { game.drawIcon(in: $0, rect: $1) })
                let img = try XCTUnwrap(c.image, game.id)
                XCTAssertEqual(img.size, BubbleRenderer.size, game.id)
                XCTAssertEqual(c.caption, game.descriptor.name)
                XCTAssertFalse((c.subcaption ?? "").isEmpty)
                images.append(img)
            }
        }
        // Contact sheet for review -> re/shots/bubbles_test.png (simulator tests can write to the host checkout).
        let cell = BubbleRenderer.size, gap: CGFloat = 12
        let rows = (images.count + 1) / 2
        let sheet = GameArt.image(size: CGSize(width: cell.width * 2 + gap * 3, height: (cell.height + gap) * CGFloat(rows) + gap),
                                  scale: 2) { ctx, rect in
            ctx.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor)
            ctx.fill(rect)
            for (i, img) in images.enumerated() {
                let o = CGPoint(x: gap + CGFloat(i % 2) * (cell.width + gap), y: gap + CGFloat(i / 2) * (cell.height + gap))
                UIBezierPath(roundedRect: CGRect(origin: o, size: cell), cornerRadius: 18).addClip()
                img.draw(in: CGRect(origin: o, size: cell))
                ctx.resetClip()
            }
        }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("re/shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? sheet.pngData()?.write(to: dir.appendingPathComponent("bubbles_test.png"))
    }

    @MainActor func testSpriteKitFontResolvesToSFPro() {
        for w in [UIFont.Weight.regular, .medium, .semibold, .bold, .heavy, .black] {
            let name = Theme.skFontName(w)
            XCTAssertNotNil(UIFont(name: name, size: 12), "\(name) must resolve (SKLabelNode falls back to Times otherwise)")
            XCTAssertNotEqual(UIFont(name: name, size: 12)?.familyName, "Times New Roman")
        }
    }

    /// The result card at iPhone SE width: long names + seat score line + two buttons must stay inside the card.
    @MainActor func testActionPanelFitsSmallWidth() {
        let panel = ActionPanel()
        let items = [ActionPanel.ScoreItem(name: "Player 1", score: "12", color: Theme.seatColor(0)),
                     ActionPanel.ScoreItem(name: "Player 2", score: "11", color: Theme.seatColor(1))]
        panel.configure(title: "Player 1 wins", subtitle: nil, style: .lose, eyebrow: "Match over", scores: items,
                        primary: ("Rematch", {}), secondary: ("Close", {}))
        let width: CGFloat = 375 - 28
        let size = panel.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                 verticalFittingPriority: .fittingSizeLevel)
        panel.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        panel.layoutIfNeeded()
        XCTAssertGreaterThan(size.height, 120)
        XCTAssertLessThan(size.height, 200, "card should stay compact (panelZone is 150)")
        let buttons = allSubviews(of: panel).compactMap { $0 as? PillButton }
        XCTAssertEqual(buttons.count, 2)
        for b in buttons {
            let f = b.convert(b.bounds, to: panel)
            XCTAssertTrue(panel.bounds.insetBy(dx: 8, dy: 8).contains(f), "button \(f) outside card \(panel.bounds)")
        }
        XCTAssertEqual(ActionPanel.scoreLine(items).string.contains("Player 2  11"), true)
    }

    private func allSubviews(of v: UIView) -> [UIView] { v.subviews + v.subviews.flatMap { allSubviews(of: $0) } }
}

extension SeededRandom {
    /// First two outputs for raw seed 1, stream 0. FROZEN FOREVER: if this changes, every match ever sent replays differently.
    static let golden: [UInt64] = [16370461092467808051, 2407658645704656535]
}

/// Avatars (ported from bRUSH): the code string, wire profiles, rendering and how they ride along with matches.
final class AvatarTests: XCTestCase {
    func testAvatarCodeRoundTrip() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var p = AvatarParts.random(using: &g)
            if Bool.random() { p.shirt = nil }
            XCTAssertEqual(AvatarParts(code: p.code), p, p.code)
            XCTAssertLessThanOrEqual(p.code.count, AvatarParts.maxCodeLength)
        }
        let p = AvatarParts(code: "v1.bg3.b2.s5.e1.m4.h17.f0")
        XCTAssertEqual(p, AvatarParts(background: 3, body: 2, shirt: 5, eyes: 1, mouth: 4, hair: 17, facialHair: nil))
        XCTAssertEqual(p?.code, "v1.bg3.b2.s5.e1.m4.h17.f0")
        XCTAssertEqual(p?.layers, ["avatar/background_3", "avatar/body_2", "avatar/shirt_5", "avatar/eyes_1",
                                   "avatar/mouth_4", "avatar/hair_17"])
    }

    func testAvatarCodeIsForgiving() {
        // Missing parts = none; unknown keys (a newer app) ignored; out-of-range parts dropped; background falls back to 1.
        XCTAssertEqual(AvatarParts(code: "v1.h3"), AvatarParts(background: 1, hair: 3))
        XCTAssertEqual(AvatarParts(code: "v2.bg4.h3.zz9.glasses2"), AvatarParts(background: 4, hair: 3))
        XCTAssertEqual(AvatarParts(code: "v1.bg99.b8.h57.f10"), AvatarParts(background: 1, facialHair: 10))
        XCTAssertEqual(AvatarParts(code: " V1.BG2.B1 "), AvatarParts(background: 2, body: 1))
        XCTAssertEqual(AvatarParts(code: "v1..bg2...b1."), AvatarParts(background: 2, body: 1))
        for junk in ["", "v1", "hello", "bg3.b2", "v1.bg3|x", "v.bg3", "v1.bg-3", "v1.b99999999999999999999",
                     "v1." + String(repeating: "b1.", count: 30), "v1.bg3.b2\u{0}", "v1.bg3.b２"] {
            XCTAssertNil(AvatarParts(code: junk), junk)
        }
        // Setting through the subscript keeps ranges.
        var q = AvatarParts()
        q[.hair] = 0; XCTAssertNil(q.hair)
        q[.background] = 22; XCTAssertEqual(q.background, 1)
        for part in AvatarParts.Part.allCases { q[part] = part.count; XCTAssertEqual(q[part], part.count) }
    }

    func testProfileWireSanitizing() {
        let a = AvatarParts(background: 3, body: 2, hair: 9)
        let p = PlayerProfile(avatar: a, name: "  Dana\n  Lee \u{202E}|x ")
        XCTAssertEqual(p.name, "Dana Lee x")
        XCTAssertEqual(PlayerProfile(wire: p.wire), p)
        XCTAssertEqual(PlayerProfile(wire: "|Sam").name, "Sam")
        XCTAssertNil(PlayerProfile(wire: "|Sam").avatar)
        XCTAssertEqual(PlayerProfile(wire: a.code).avatar, a)
        XCTAssertTrue(PlayerProfile(wire: "").isEmpty)
        XCTAssertTrue(PlayerProfile(wire: "garbage").isEmpty)
        XCTAssertTrue(PlayerProfile(wire: String(repeating: "x", count: 65)).isEmpty, "over 64 characters is dropped")
        let long = PlayerProfile(avatar: a, name: String(repeating: "W", count: 80))
        XCTAssertEqual(long.name?.count, PlayerProfile.maxNameLength)
        XCTAssertLessThanOrEqual(long.wire.count, 64)
        let zalgo = "a" + String(repeating: "\u{0301}", count: 40) + "b"
        XCTAssertEqual(PlayerProfile.sanitizedName(zalgo), "b")
        XCTAssertNil(PlayerProfile.sanitizedName(" \n\t "))
    }

    func testProfileStoreSavesAndSanitizes() {
        let d = UserDefaults(suiteName: "gr-tests-profile")!
        d.removePersistentDomain(forName: "gr-tests-profile")
        let store = ProfileStore(defaults: d)
        XCTAssertNil(store.avatar)
        XCTAssertEqual(store.wireProfile, "")
        let a = AvatarParts(background: 7, body: 1, shirt: 2, eyes: 3, mouth: 4, hair: 5, facialHair: 6)
        store.save(avatar: a, name: "  Noa  ")
        XCTAssertEqual(ProfileStore(defaults: d).avatar, a)
        XCTAssertEqual(ProfileStore(defaults: d).displayName, "Noa")
        XCTAssertEqual(store.wireProfile, a.code + "|Noa")
        store.displayName = ""
        XCTAssertNil(store.displayName)
        XCTAssertEqual(store.wireProfile, a.code)
    }

    @MainActor func testEveryPartAssetIsBundledAndRenders() throws {
        for part in AvatarParts.Part.allCases {
            for n in 1...part.count {
                XCTAssertNotNil(AvatarRenderer.asset(part.assetName(n)), "missing asset \(part.assetName(n))")
            }
        }
        XCTAssertNil(AvatarRenderer.asset("avatar/hair_57"))
        XCTAssertNil(AvatarRenderer.image(code: "", diameter: 44))
        XCTAssertNil(AvatarRenderer.image(code: "|Just a name", diameter: 44))
        let img = try XCTUnwrap(AvatarRenderer.image(code: "v1.bg5.b3.s8.e3.m2.h30.f2|Dana", diameter: 44, scale: 2))
        XCTAssertEqual(img.size, CGSize(width: 44, height: 44))
        XCTAssertTrue(AvatarRenderer.image(code: "v1.bg5.b3.s8.e3.m2.h30.f2", diameter: 44, scale: 2) === img, "cached")
        let tile = AvatarRenderer.optionTile(AvatarParts(), part: .eyes, variant: 2, side: 60, scale: 2)
        XCTAssertEqual(tile.size, CGSize(width: 60, height: 60))
    }

    // MARK: Wire

    private typealias R = FourInARowRules
    private var d: GameDescriptor { FourInARowGame.descriptor }

    private func record(profiles: [String] = []) throws -> (MatchRecord<R>, R.State) {
        var rec = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "m-av", seed: MatchSeed(11),
                                 players: ["a", "b"], options: [:], moves: [], profiles: profiles)
        rec.moves = [.init(seat: 0, move: .init(c: 3)), .init(seat: 1, move: .init(c: 2))]
        return (rec, try MatchEngine.replay(rec).last!)
    }

    func testProfilesTravelAndAreSanitized() throws {
        let p0 = PlayerProfile(avatar: AvatarParts(background: 2, hair: 4), name: "Ana").wire
        let (rec, final) = try record(profiles: [p0, String(repeating: "z", count: 300)])
        let url = try MatchCodec.encode(rec, finalState: final, senderID: "a")
        let out = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: d)
        XCTAssertEqual(out.record.profiles, [p0, ""], "oversized entries become unknown, never a broken match")
        XCTAssertEqual(out.record.moves, rec.moves)
    }

    func testOldPacketsWithoutProfilesStillOpen() throws {
        // A record without profiles encodes exactly the old layout (no "a" key)...
        let (rec, final) = try record()
        let url = try MatchCodec.encode(rec, finalState: final, senderID: "a")
        let json = try MatchPacket.open(url).json
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertNil(obj["a"])
        // ...and old packets open with every profile unknown.
        let out = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: d)
        XCTAssertEqual(out.record.profiles, ["", ""])
        XCTAssertEqual(out.record.profile(of: 5), "")
        // A hand-written legacy packet (wire format 1, before profiles existed).
        let legacy = #"{"f":1,"g":"four-in-a-row","h":"\#(MatchEngine.fingerprintHash(R.self, final))","i":"m-old","m":[{"m":{"c":3},"s":0},{"m":{"c":2},"s":1}],"p":["a","b"],"r":\#(d.rulesVersion),"s":"b"}"#
        let legacyURL = MatchPacket.makeURL(gameID: d.id, json: Data(legacy.utf8))
        let old = try MatchCodec.decode(try MatchPacket.open(legacyURL), as: R.self, descriptor: d)
        XCTAssertEqual(old.record.matchID, "m-old")
        XCTAssertEqual(old.record.profiles, ["", ""])
    }

    func testNewPacketsStillReadableByOldApps() throws {
        // Old apps decode WireMatch without "a": JSONDecoder ignores the extra key.
        struct OldWire: Decodable { var f: Int; var g: String; var i: String; var p: [String]; var h: String }
        let (rec, final) = try record(profiles: ["v1.bg1.b1.s0.e0.m0.h0.f0", ""])
        let url = try MatchCodec.encode(rec, finalState: final, senderID: "a")
        let json = try MatchPacket.open(url).json
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains(#""a":["#))
        XCTAssertEqual(try JSONDecoder().decode(OldWire.self, from: json).i, "m-av")
    }

    @MainActor func testSessionStampsOwnSeatOnly() throws {
        let store = MatchStore(defaults: UserDefaults(suiteName: "gr-tests")!, prefix: "t.av.")
        store.reset()
        let me = AvatarTransport(id: "p1", profile: PlayerProfile(avatar: AvatarParts(background: 4, body: 2), name: "Me").wire)
        let s1 = GameSession<R>.make(.new(), descriptor: d, transport: me, store: store)
        XCTAssertEqual(s1.profile(for: 0), me.localProfileCode)
        XCTAssertNotNil(s1.submit(.init(c: 3)))
        let t1 = try XCTUnwrap(s1.outgoingTurn(names: ["You", "Friend"], iconDrawer: { _, _ in }))
        s1.markDelivered()

        // The friend opens it: sees my profile, writes theirs into seat 1 only.
        let friendStore = MatchStore(defaults: UserDefaults(suiteName: "gr-tests")!, prefix: "t.av2.")
        friendStore.reset()
        let friend = AvatarTransport(id: "p2", profile: AvatarParts(background: 9, hair: 1).code)
        let s2 = GameSession<R>.make(.open(t1.url), descriptor: d, transport: friend, store: friendStore)
        XCTAssertNil(s2.problem)
        XCTAssertEqual(s2.profile(for: 0), me.localProfileCode)
        XCTAssertEqual(s2.profile(for: 1), friend.localProfileCode)
        XCTAssertNotNil(s2.submit(.init(c: 4)))
        let t2 = try XCTUnwrap(s2.outgoingTurn(names: ["Friend", "You"], iconDrawer: { _, _ in }))
        let back = try MatchCodec.decode(try MatchPacket.open(t2.url), as: R.self, descriptor: d)
        XCTAssertEqual(back.record.profiles, [me.localProfileCode, friend.localProfileCode])

        // Back on my phone my seat always shows my CURRENT profile, whatever the packet says.
        me.profile = AvatarParts(background: 12).code
        let s3 = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: store)
        XCTAssertEqual(s3.profile(for: 0), me.localProfileCode)
        XCTAssertEqual(s3.profile(for: 1), friend.localProfileCode)
    }
}

/// Settings shared with the home-screen app (look, haptics) — stage B.
final class SharedSettingsTests: XCTestCase {
    func testHapticsSwitchPersistsAndDefaultsOn() {
        let key = "gr.haptics"
        let saved = SharedDefaults.store.object(forKey: key)
        defer { SharedDefaults.store.set(saved, forKey: key) }
        SharedDefaults.store.removeObject(forKey: key)
        XCTAssertTrue(Haptics.isEnabled, "haptics are on until the user turns them off")
        Haptics.isEnabled = false
        XCTAssertFalse(Haptics.isEnabled)
        XCTAssertEqual(SharedDefaults.store.object(forKey: key) as? Bool, false)
        Haptics.impact(.light); Haptics.selection(); Haptics.notify(.success)   // silenced, must not crash
        Haptics.isEnabled = true
        XCTAssertTrue(Haptics.isEnabled)
    }

    /// The look is stored in the shared defaults; a change made by the other process (app <-> Messages) is picked
    /// up by `reloadStoredMode()` and announced.
    func testThemeModeLivesInSharedDefaultsAndReloads() throws {
        try XCTSkipIf(Theme.sceneOverride != nil, "a host is forcing a look")
        try XCTSkipIf(UserDefaults.standard.string(forKey: "themeMode") != nil, "-themeMode launch override")
        let key = "gr.themeMode"
        let original = Theme.mode
        defer { Theme.mode = original }
        Theme.mode = original == .dusk ? .daylight : .dusk   // (setting the current mode is a no-op)
        Theme.mode = .daylight
        XCTAssertEqual(SharedDefaults.store.string(forKey: key), "daylight")
        Theme.mode = .dusk
        XCTAssertEqual(SharedDefaults.store.string(forKey: key), "dusk")
        Theme.mode = .daylight
        // The other process switches back to Dusk behind our back.
        SharedDefaults.store.set("dusk", forKey: key)
        XCTAssertEqual(Theme.mode, .daylight, "cached until reloaded")
        let posted = expectation(forNotification: Theme.didChange, object: nil)
        Theme.reloadStoredMode()
        wait(for: [posted], timeout: 1)
        XCTAssertEqual(Theme.mode, .dusk)
        // Garbage in the store falls back to Dusk.
        SharedDefaults.store.set("neon", forKey: key)
        Theme.reloadStoredMode()
        XCTAssertEqual(Theme.mode, .dusk)
    }

    func testProfileStoreUsesSharedDefaults() {
        XCTAssertEqual(ProfileStore.appGroup, SharedDefaults.appGroup)
        XCTAssertEqual(SharedDefaults.appGroup, "group.com.meidadtroper.gameroom")
        // Unsigned simulator builds have no group container: everything falls back to the standard defaults.
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedDefaults.appGroup) == nil {
            XCTAssertFalse(SharedDefaults.isShared)
        }
        let posted = expectation(forNotification: ProfileStore.didChange, object: nil)
        ProfileStore.shared.reloadFromStore()
        wait(for: [posted], timeout: 1)
    }
}

@MainActor private final class AvatarTransport: MatchTransport {
    let id: String
    var profile: String
    init(id: String, profile: String) { self.id = id; self.profile = profile }
    var localPlayerID: String { id }
    var conversationKey: String { "c-av" }
    var sendTitle: String { "Send" }
    var localProfileCode: String { profile }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
