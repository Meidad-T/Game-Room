import UIKit
import SpriteKit

/// Categories shown as sections in the game picker.
public enum GameCategory: String, CaseIterable, Codable {
    /// Newly added games (shown first in the picker).
    case new = "New"
    case sports = "Sports"
    case board = "Board"
    case cards = "Cards"
    case word = "Word"
    case arcade = "Arcade"
    case party = "Party"
}

/// Static facts about a game.
public struct GameDescriptor {
    /// Stable id, lowercase letters/digits/dashes. NEVER change it after release (it is inside every
    /// message that was ever sent).
    public var id: String
    public var name: String
    public var tagline: String
    public var category: GameCategory
    /// Number of players. 2 for now.
    public var seats: Int
    /// Bump whenever a change to rules/physics would replay old moves differently. Phones only play
    /// matches whose rules version equals theirs (they ask the friend to update otherwise).
    public var rulesVersion: Int
    /// Brand color of the game (icon background, bubble, accents).
    public var accent: UInt32
    /// Lower sorts first inside its category.
    public var sortKey: Int
    /// Hidden games are only listed in the Lab (work in progress).
    public var isHidden: Bool
    /// Score-attack games where knowing the friend's score up front is part of the fun: the live bubble shows the
    /// score (and "You win" / "You lost") without waiting for the replay to be watched. Default false = spoiler-free.
    public var revealsScoresInBubble: Bool

    public init(id: String, name: String, tagline: String, category: GameCategory, seats: Int = 2,
                rulesVersion: Int = 1, accent: UInt32, sortKey: Int = 100, isHidden: Bool = false,
                revealsScoresInBubble: Bool = false) {
        self.id = id; self.name = name; self.tagline = tagline; self.category = category; self.seats = seats
        self.rulesVersion = rulesVersion; self.accent = accent; self.sortKey = sortKey; self.isHidden = isHidden
        self.revealsScoresInBubble = revealsScoresInBubble
    }
}

/// Marker the catalog finds at runtime. Don't adopt directly — adopt `GamePlugin`.
public protocol GameRegistrant: AnyObject {
    static var registration: AnyGame { get }
}

/// ONE GAME = one `GamePlugin` class + its `GameRules` + its `GameStage`.
///
/// Make it a `final class` that subclasses `NSObject` — that's all the registration there is:
/// `GameCatalog` discovers every plugin compiled into the app at launch. No list to edit, no core
/// file to touch.
///
///     final class HoopsGame: NSObject, GamePlugin {
///         typealias Rules = HoopsRules
///         static let descriptor = GameDescriptor(id: "hoops", name: "Hoops", ...)
///         static func makeStage() -> GameStage<HoopsRules> { HoopsStage() }
///         static func drawIcon(in ctx: CGContext, rect: CGRect) { ... }
///     }
public protocol GamePlugin: GameRegistrant {
    associatedtype Rules: GameRules
    static var descriptor: GameDescriptor { get }
    /// A fresh SpriteKit stage that renders this game and turns touches into `Rules.Move`s.
    @MainActor static func makeStage() -> GameStage<Rules>
    /// `true` once the game draws a Daylight look (docs/DESIGN.md §8). Games without it always show Dusk in-game.
    static var supportsDaylight: Bool { get }
    /// Draws the picker icon (and bubble art) filling `rect` — background included. Core rounds the corners.
    @MainActor static func drawIcon(in ctx: CGContext, rect: CGRect)
}

extension GamePlugin {
    public static var registration: AnyGame { AnyGame(self) }
    public static var supportsDaylight: Bool { false }

    @MainActor public static func drawIcon(in ctx: CGContext, rect: CGRect) {
        GameArt.defaultIcon(in: ctx, rect: rect, descriptor: descriptor)
    }
}
