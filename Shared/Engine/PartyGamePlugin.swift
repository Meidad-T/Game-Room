import UIKit

/// The two kinds of games in the catalog.
public enum GameKind: Equatable {
    /// A `GamePlugin`: turns travel inside iMessage (rules, replays, bubbles, contract tests).
    case match
    /// A `PartyGamePlugin`: played on ONE phone passed around the room; nothing is sent to the chat.
    case party
}

/// What a one-phone party game gets from its container (the Messages extension or the Lab).
public struct PartyContext {
    /// Leave the game: Messages collapses to the drawer, the Lab goes back to its picker.
    /// Save your state BEFORE calling this (the container may remove the screen at once).
    public let close: @MainActor () -> Void
    public init(close: @escaping @MainActor () -> Void) { self.close = close }
}

/// ONE PARTY GAME = one `PartyGamePlugin` class + its own UIKit screens. Played on one phone that is passed around:
/// nothing is sent to the chat, so there is no GameRules / GameStage / host / bubble / match contract test.
/// Registration is the same as `GamePlugin` (`final class X: NSObject, PartyGamePlugin`), discovery is automatic.
///
/// `descriptor.seats` means "max players" here and `rulesVersion` is unused. The screen must support both looks
/// (docs/DESIGN.md §8). It is added as a child view controller, so it can `present` its own sheets and alerts.
public protocol PartyGamePlugin: GameRegistrant {
    static var descriptor: GameDescriptor { get }
    /// The whole game UI (intro, setup, play...). Persist your own state (the container may remove you any time).
    @MainActor static func makeViewController(context: PartyContext) -> UIViewController
    /// Draws the picker icon filling `rect` — background included. Core rounds the corners.
    @MainActor static func drawIcon(in ctx: CGContext, rect: CGRect)
}

extension PartyGamePlugin {
    public static var registration: AnyGame { AnyGame(party: self) }

    @MainActor public static func drawIcon(in ctx: CGContext, rect: CGRect) {
        GameArt.defaultIcon(in: ctx, rect: rect, descriptor: descriptor)
    }
}

extension AnyGame {
    /// One-phone party game (never sent to the chat, never opened from a message).
    public var isLocalOnly: Bool { kind == .party }

    /// The party game's screen. Match games: use `makeHost`.
    @MainActor public func makePartyScreen(_ context: PartyContext) -> UIViewController {
        guard let make = partyScreen else { preconditionFailure("\(id) is a match game: use makeHost") }
        return make(context)
    }
}

extension GameCatalog {
    /// Games that travel in iMessage (contract tests, bubble galleries, message opening). Party games excluded.
    public static var matchGames: [AnyGame] { all.filter { $0.kind == .match } }
}
