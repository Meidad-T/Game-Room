import UIKit

/// Registration for Math Quiz. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class MathQuizGame: NSObject, GamePlugin {
    typealias Rules = MathQuizRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "math-quiz", name: "Math Quiz", tagline: "Pick the right answer, fast. 2 rounds, 5 questions. Lowest time wins.",
        category: .time, rulesVersion: 1, accent: 0xFF4F9A, sortKey: 5, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<MathQuizRules> { MathQuizStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) { MathQuizArt.drawIcon(ctx, rect) }
}
