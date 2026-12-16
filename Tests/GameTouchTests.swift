import XCTest
import SpriteKit
@testable import GameRoomLab

/// Messages' resize / collapse pan vs in-game drags (`GameSKView` + `GameStage.allowsMessagesResize(at:)`).
/// The real Messages gesture can't run here; these tests pin the decisions the view hands to UIKit.
@MainActor final class GameTouchTests: XCTestCase {
    private let size = CGSize(width: 375, height: 667)

    func testTouchStartsTrackEachTouchUntilItEnds() {
        let starts = GameTouchStarts()
        let a = NSObject(), b = NSObject()
        starts.begin(a, at: CGPoint(x: 10, y: 20))
        starts.begin(b, at: CGPoint(x: 30, y: 40))
        XCTAssertEqual(starts.points, [CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)])
        starts.begin(a, at: CGPoint(x: 50, y: 60))                    // same touch again: replaced, not duplicated
        XCTAssertEqual(starts.points, [CGPoint(x: 30, y: 40), CGPoint(x: 50, y: 60)])
        starts.end(b)
        XCTAssertEqual(starts.points, [CGPoint(x: 50, y: 60)])
        starts.end(a)
        XCTAssertTrue(starts.points.isEmpty)
        autoreleasepool {
            let gone = NSObject()
            starts.begin(gone, at: .zero)
        }
        XCTAssertTrue(starts.points.isEmpty, "a touch object that went away must not keep blocking")
    }

    func testForeignRecognizerAsksThePolicyWithTheTouchStart() {
        let container = UIView(frame: CGRect(origin: .zero, size: size))
        let sk = GameSKView(frame: container.bounds)
        container.addSubview(sk)
        let foreign = UIPanGestureRecognizer()          // stands in for Messages' resize pan (not on our view)
        container.addGestureRecognizer(foreign)
        let own = UIPanGestureRecognizer()
        sk.addGestureRecognizer(own)

        XCTAssertTrue(sk.gestureRecognizerShouldBegin(foreign), "no policy = plain SKView behaviour")

        var asked: [CGPoint] = []
        var answer = false
        sk.allowsForeignGesture = { p in asked.append(p); return answer }
        let touch = NSObject()
        sk.touchStarts.begin(touch, at: CGPoint(x: 120, y: 400))
        XCTAssertFalse(sk.gestureRecognizerShouldBegin(foreign), "stage blocks -> Messages' pan fails")
        XCTAssertEqual(asked, [CGPoint(x: 120, y: 400)], "decided from where the touch began")
        XCTAssertTrue(sk.gestureRecognizerShouldBegin(own), "our own recognizers are never blocked")
        XCTAssertEqual(asked.count, 1, "own recognizers don't consult the stage")
        answer = true
        XCTAssertTrue(sk.gestureRecognizerShouldBegin(foreign))
        sk.touchStarts.end(touch)
    }

    func testDefaultStagePolicyBlocksDuringTheTurnExceptTheTopStrip() {
        let sk = GameSKView(frame: CGRect(origin: .zero, size: size))
        let stage = GameStage<FourInARowRules>(size: size)
        sk.presentScene(stage)
        stage.insets = UIEdgeInsets(top: 150, left: 0, bottom: 40, right: 0)
        XCTAssertEqual(stage.messagesResizeEdge, size.height - 150)

        // Input off (replay, waiting, result): Messages may always resize.
        for y in stride(from: 1, to: size.height, by: 40) {
            XCTAssertTrue(stage.allowsMessagesResize(at: CGPoint(x: 180, y: y)))
        }
        // Local turn: only touches that began above playArea (safe area / grabber) go to Messages.
        stage.setInputEnabled(true)
        XCTAssertFalse(stage.allowsMessagesResize(at: CGPoint(x: 180, y: 300)))
        XCTAssertFalse(stage.allowsMessagesResize(at: CGPoint(x: 10, y: size.height - 151)))
        XCTAssertTrue(stage.allowsMessagesResize(at: CGPoint(x: 10, y: size.height - 150)))
        XCTAssertTrue(stage.allowsMessagesResize(at: CGPoint(x: 300, y: size.height - 5)))
        // The view-coordinate entry point (y down) the host uses.
        XCTAssertTrue(stage.allowsMessagesResize(fromViewPoint: CGPoint(x: 180, y: 20)))
        XCTAssertFalse(stage.allowsMessagesResize(fromViewPoint: CGPoint(x: 180, y: 400)))

        // No top inset at all: the top 24 pt still count as "from the top".
        stage.insets = .zero
        XCTAssertEqual(stage.messagesResizeEdge, size.height - GameStage<FourInARowRules>.messagesResizeMinStrip)
        XCTAssertTrue(stage.allowsMessagesResize(at: CGPoint(x: 180, y: size.height - 10)))
        XCTAssertFalse(stage.allowsMessagesResize(at: CGPoint(x: 180, y: size.height - 40)))
        stage.setInputEnabled(false)
        XCTAssertTrue(stage.allowsMessagesResize(at: CGPoint(x: 180, y: size.height - 40)))
    }

    /// Real hosts, real stages: during the local turn every touch that starts on the game (8 Ball: table, power bar,
    /// FINE wheel, spin, ball in hand) keeps it; touches from the very top and every touch once input is off don't.
    func testHostsWireTheirStagesIntoTheView() throws {
        for id in ["eight-ball", "four-in-a-row", "darts", "hoops", "cup-pong"] {
            let game = try XCTUnwrap(GameCatalog.game(id: id), id)
            let host = makeHost(game)
            let sk = try XCTUnwrap(host.view.subviews.compactMap { $0 as? GameSKView }.first, id)
            let stage = try XCTUnwrap(sk.scene, id)
            XCTAssertNotNil(sk.allowsForeignGesture, id)
            let hudBottom = size.height - stageEdge(stage)
            // Everything below the score bar is the game's while it's our turn.
            for y in stride(from: hudBottom + 4, to: size.height - 2, by: 23) {
                for x in stride(from: CGFloat(4), to: size.width, by: 37) {
                    XCTAssertFalse(sk.foreignGestureAllowed(startingAt: [CGPoint(x: x, y: y)]), "\(id) at \(x),\(y)")
                }
            }
            XCTAssertTrue(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: 2)]), id)
            setInput(false, on: stage)
            XCTAssertTrue(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: 400)]), "\(id): input off")
        }
    }

    /// Color Contest draws its own header instead of the HUD: swipes from the header may still collapse the card,
    /// touches on the sheet (buttons, rounds chooser) keep theirs during the turn.
    func testColorContestHeaderActsLikeTheScoreBar() throws {
        let host = makeHost(try XCTUnwrap(GameCatalog.game(id: "color-contest")))
        let sk = try XCTUnwrap(host.view.subviews.compactMap { $0 as? GameSKView }.first)
        let stage = try XCTUnwrap(sk.scene as? GameStage<ColorContestRules>)
        XCTAssertTrue(stage.isInputEnabled)
        XCTAssertTrue(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: 60)]), "header")
        XCTAssertFalse(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: size.height - 40)]), "sheet buttons")
        XCTAssertFalse(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: size.height / 2 + 60)]), "sheet")
        stage.setInputEnabled(false)
        XCTAssertTrue(sk.foreignGestureAllowed(startingAt: [CGPoint(x: 180, y: size.height - 40)]))
    }

    // MARK: Helpers

    /// A host laid out at `size` (no window needed: the first layout presents the stage and starts the turn).
    private func makeHost(_ game: AnyGame) -> UIViewController {
        let store = MatchStore(defaults: UserDefaults(suiteName: "gr-touch-tests")!, prefix: "t.touch.\(game.id).")
        store.reset()
        let host = game.makeHost(.new(), transport: TouchTestTransport(), store: store)
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return host
    }

    private func stageEdge(_ scene: SKScene) -> CGFloat {
        (scene as? GameStage<EightBallRules>)?.messagesResizeEdge
            ?? (scene as? GameStage<FourInARowRules>)?.messagesResizeEdge
            ?? (scene as? GameStage<DartsRules>)?.messagesResizeEdge
            ?? (scene as? GameStage<HoopsRules>)?.messagesResizeEdge
            ?? (scene as? GameStage<CupPongRules>)?.messagesResizeEdge
            ?? size.height
    }

    private func setInput(_ on: Bool, on scene: SKScene) {
        (scene as? GameStage<EightBallRules>)?.setInputEnabled(on)
        (scene as? GameStage<FourInARowRules>)?.setInputEnabled(on)
        (scene as? GameStage<DartsRules>)?.setInputEnabled(on)
        (scene as? GameStage<HoopsRules>)?.setInputEnabled(on)
        (scene as? GameStage<CupPongRules>)?.setInputEnabled(on)
    }
}

@MainActor private final class TouchTestTransport: MatchTransport {
    var localPlayerID: String { "touch-p1" }
    var conversationKey: String { "touch-tests" }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }
    var sendTitle: String { "Send" }
    func deliver(_ turn: OutgoingTurn) {}
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
