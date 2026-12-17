import UIKit

/// Registration for Color Mixer. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class ColorMixerGame: NSObject, GamePlugin {
    typealias Rules = ColorMixerRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "color-mixer", name: "Color Mixer", tagline: "Pour five paints, mix, and match the color. Closest wins.",
        category: .paint, rulesVersion: 1, accent: 0x23B5C8, sortKey: 20, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<ColorMixerRules> { ColorMixerStage() }

    /// A paint bucket on a dusk tile: unmixed rings of red / yellow / blue inside and three drips down the front.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        ColorMixerArt.drawIcon(ctx, rect)
    }
}
