import XCTest

/// Drives the REAL Messages app in the simulator: open a chat, open Game Room from the app drawer,
/// play a move, send it, reopen the bubble. Install GameRoom.app on the simulator first.
/// Screenshots + UI dumps go to $GR_SHOTS (pass TEST_RUNNER_GR_SHOTS=/path to xcodebuild).
final class MessagesFlowTests: XCTestCase {
    private var outDir: String { ProcessInfo.processInfo.environment["GR_SHOTS"] ?? NSTemporaryDirectory() }
    private let sms = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
        let tree = XCTAttachment(string: sms.debugDescription)
        tree.name = name + ".txt"
        tree.lifetime = .keepAlways
        add(tree)
        let a = XCTAttachment(screenshot: shot)
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapFirst(_ queries: [XCUIElement], timeout: TimeInterval = 4) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for q in queries where q.exists && q.isHittable { q.tap(); return true }
            usleep(200_000)
        }
        return false
    }

    func testPlayFourInARowInMessages() throws {
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        sms.launch()
        sleep(2)
        // Open the first conversation.
        _ = tapFirst([sms.cells.element(boundBy: 0), sms.staticTexts["+1 (888) 555-1212"]])
        _ = tapFirst([sms.buttons["Continue"], sms.staticTexts["Continue"]], timeout: 3)
        sleep(1)
        snap("01_chat")

        // App drawer: "+" button, then "More" if Game Room isn't listed directly.
        _ = tapFirst([sms.buttons["add"], sms.buttons["Apps"], sms.buttons["More"], sms.buttons["plus"], sms.buttons["Add"],
                      sms.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'app'")).firstMatch])
        sleep(2)
        snap("02_plus")
        let ours = sms.cells.matching(NSPredicate(format: "label == 'Game Room' OR identifier CONTAINS[c] 'gameroom'")).firstMatch
        let more = sms.cells.matching(NSPredicate(format: "label == 'More'")).firstMatch
        var opened = false
        for _ in 0..<8 {
            if ours.exists && ours.frame.minY > 80 && ours.frame.maxY < 860 { usleep(500_000); ours.tap(); opened = true; break }
            if more.exists && more.isHittable { more.tap(); sleep(2); snap("03_more"); continue }
            sms.cells.element(boundBy: 2).swipeUp()
            usleep(600_000)
        }
        XCTAssertTrue(opened, "Game Room not found in the app drawer")
        sleep(4)
        snap("04_compact")

        // Pick Four in a Row in our picker.
        _ = tapFirst([sms.cells["Four in a Row"], sms.otherElements["Four in a Row"],
                      sms.staticTexts["Four in a Row"]], timeout: 6)
        sleep(4)
        snap("05_expanded")

        // Tap the middle column of the board (roughly center-bottom of the screen).
        let window = sms.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).tap()
        sleep(3)
        snap("06_after_move")

        // Send panel -> inserts the message into the compose field.
        _ = tapFirst([sms.buttons["Send"]], timeout: 6)
        sleep(3)
        snap("07_composed")
        // Tap Messages' send arrow.
        _ = tapFirst([sms.buttons["sendButton"], sms.buttons["Send"],
                      sms.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'send'")).firstMatch], timeout: 4)
        sleep(3)
        snap("08_sent")
    }
}
