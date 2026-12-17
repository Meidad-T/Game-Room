import UIKit

/// Registration for Pile Up (docs/specs/PILE_UP.md): a live 2–8 player shedding card game. Being an `NSObject` +
/// `GamePlugin` is all it takes to appear in the picker; live games open in the lobby automatically.
final class PileUpGame: NSObject, GamePlugin {
    typealias Rules = PileUpRules

    static var supportsDaylight: Bool { true }

    /// The coral of the cards (PileUpArt.Pal.dusk.card[0]).
    static let accent: UInt32 = 0xFF7E68

    static let descriptor = GameDescriptor(
        id: "pile-up", name: "Pile Up", tagline: "Match a color, stack the draws, dump a whole hand. 2–8 players, live.",
        category: .partyOnline, seats: 8, rulesVersion: 1, accent: accent, sortKey: 15, revealsScoresInBubble: true,
        live: LivePlay(minSeats: 2, turnSeconds: 25))

    static func makeStage() -> GameStage<PileUpRules> { PileUpStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) { PileUpIcon.drawIcon(in: ctx, rect: rect) }
}
