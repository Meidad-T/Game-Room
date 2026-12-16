import XCTest
@testable import GameRoomLab

/// The party-game kind (one phone, nothing sent): discovery, kept out of the match contract, screens build.
final class PartyGameTests: XCTestCase {
    func testPartyGamesAreDiscoveredButKeptOutOfTheMatchContract() {
        XCTAssertEqual(GameCatalog.game(id: "spin-the-bottle")?.kind, .party)
        let party = GameCatalog.all.filter(\.isLocalOnly)
        XCTAssertFalse(party.isEmpty)
        XCTAssertEqual(GameCatalog.matchGames.count + party.count, GameCatalog.all.count)
        XCTAssertFalse(GameCatalog.matchGames.contains { $0.isLocalOnly })
        XCTAssertTrue(GameCatalog.matchGames.contains { $0.id == "four-in-a-row" })
        for g in party { XCTAssertFalse(g.selfTest().passed, g.id) }   // a loud guard, not a crash
    }

    @MainActor func testEveryPartyGameBuildsItsScreenAndIcon() {
        for g in GameCatalog.all where g.isLocalOnly {
            let vc = g.makePartyScreen(PartyContext(close: {}))
            vc.view.frame = CGRect(x: 0, y: 0, width: 375, height: 597)   // SE, iMessage expanded
            vc.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.subviews.isEmpty, g.id)
            XCTAssertEqual(GameArt.icon(for: g, side: 72).size, CGSize(width: 72, height: 72), g.id)
        }
    }

    /// Every Spin the Bottle screen lays out at SE size with 12 players (no crash, buttons inside the screen).
    @MainActor func testSpinTheBottleScreensLayOutAtSESize() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: SpinTheBottleSave.key)
        defer { if let saved { defaults.set(saved, forKey: SpinTheBottleSave.key) } else { SpinTheBottleSave.clear() } }
        SpinTheBottleSave.clear()
        let vc = SpinTheBottleViewController(context: PartyContext(close: {}))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 597))
        window.rootViewController = vc
        window.makeKeyAndVisible()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.screen, .intro)
        vc.startNewGame()
        XCTAssertEqual(vc.screen, .setup)
        for i in 0..<12 { vc.update { $0.addPlayer(name: "Player \(i)", truth: "t\(i)", dare: "d\(i)") } }
        vc.beginPlay()
        XCTAssertEqual(vc.screen, .play)
        vc.view.layoutIfNeeded()
        let play = try XCTUnwrap(vc.play)
        XCTAssertTrue(play.table.isSpinEnabled)
        XCTAssertEqual(play.table.seats.count, 12)
        play.showChoice(1)
        play.showCard(1, .dare)
        vc.view.layoutIfNeeded()
        XCTAssertTrue(vc.view.bounds.contains(play.convert(play.bounds, to: vc.view)))
        window.isHidden = true
    }
}
