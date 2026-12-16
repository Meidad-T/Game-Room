import UIKit

/// Registration for Spin the Bottle, the first party game (one phone passed around the room; nothing is sent to
/// the chat). Discovered automatically — nothing else references this class.
final class SpinTheBottleGame: NSObject, PartyGamePlugin {
    static let descriptor = GameDescriptor(
        id: "spin-the-bottle", name: "Spin the Bottle", tagline: "Truth or dare. Pass one phone around.",
        category: .party, seats: SpinTheBottleModel.maxPlayers, accent: SpinTheBottleArt.accent, sortKey: 20)

    static func makeViewController(context: PartyContext) -> UIViewController {
        SpinTheBottleViewController(context: context)
    }

    static func drawIcon(in ctx: CGContext, rect: CGRect) { SpinTheBottleArt.drawIcon(ctx, rect) }
}
