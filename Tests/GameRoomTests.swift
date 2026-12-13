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
