import UIKit
import SpriteKit

/// Categories shown as sections in the game picker.
public enum GameCategory: String, CaseIterable, Codable {
    /// Picker order = declaration order. Empty sections are hidden.
    /// Newly added games (shown first while they're fresh).
    case new = "New"
    /// Race-the-clock games (Math Quiz, TimeTap).
    case time = "Time"
    /// Playful one-offs: color games, arcade fun (Color Contest, Color Mixer, Burrow Bop).
    case fun = "Fun"
    case sports = "Sports"
    case arcade = "Arcade"
    /// Rhythm and singing games (Beat Pads, Sing It Back).
    case music = "Music"
    case classic = "Classic"
    /// Group games: live online (Pile Up) and one phone passed around (Spin the Bottle).
    case party = "Party"
    case board = "Board"
    case cards = "Cards"
    case word = "Word"
}


/// LIVE group play (docs/specs/LIVE_PLAY.md): a lobby before the match, `minSeats...seats` players, every move sent
/// automatically, live receive, per-entry timestamps, timeout claims and fork choice. nil on classic 2-seat games.
public struct LivePlay: Equatable {
    /// Fewest players the host may start with (`GameDescriptor.seats` = the most).
    public var minSeats: Int
    /// Seconds per ACTION: every entry resets the clock of the seat that acts next.
    public var turnSeconds: Int
    public init(minSeats: Int = 2, turnSeconds: Int = 25) {
        self.minSeats = max(1, minSeats)
        self.turnSeconds = max(1, turnSeconds)
    }
    /// `turnSeconds` in milliseconds (entry timestamps are epoch ms).
    public var turnMs: Int { turnSeconds * 1000 }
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
    /// Live group play (lobby, auto-send, timeouts; docs/specs/LIVE_PLAY.md). nil = classic turn-based (unchanged).
    /// With it, `seats` is the MOST players and a match has `live.minSeats...seats` of them.
    public var live: LivePlay?

    public init(id: String, name: String, tagline: String, category: GameCategory, seats: Int = 2,
                rulesVersion: Int = 1, accent: UInt32, sortKey: Int = 100, isHidden: Bool = false,
                revealsScoresInBubble: Bool = false, live: LivePlay? = nil) {
        self.id = id; self.name = name; self.tagline = tagline; self.category = category; self.seats = seats
        self.rulesVersion = rulesVersion; self.accent = accent; self.sortKey = sortKey; self.isHidden = isHidden
        self.revealsScoresInBubble = revealsScoresInBubble; self.live = live
    }

    /// Player counts a match of this game may have: `live.minSeats...seats` for live games, exactly `seats` otherwise.
    public var seatRange: ClosedRange<Int> {
        guard let live else { return seats...seats }
        return min(live.minSeats, seats)...seats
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
