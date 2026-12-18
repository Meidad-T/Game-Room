import UIKit

/// Registration for Beat Pads. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class BeatPadsGame: NSObject, GamePlugin {
    typealias Rules = BeatPadsRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "beat-pads", name: "Beat Pads",
        tagline: "Listen once, then tap the pattern back in time. 3 rounds, highest score wins.",
        category: .music, rulesVersion: 1, accent: 0x8C6BFF, sortKey: 10, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<BeatPadsRules> { BeatPadsStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) { BeatPadsArt.drawIcon(ctx, rect) }
}
