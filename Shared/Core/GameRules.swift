import Foundation

/// Seat index of a player in a match: 0 = the player who started the match, 1 = the next one, ...
public typealias Seat = Int

/// Everything a game needs to create a new match.
public struct MatchSetup: Equatable {
    /// Seed for ALL randomness in this match (rack order, wind, moving hoops...). Store it in your State.
    public var seed: MatchSeed
    /// Number of seats (players). `GameDescriptor.seats` for classic games; `live.minSeats...seats` for live games.
    public var seats: Int
    /// Optional game options chosen when the match was created (e.g. "mode": "hard"). Empty by default.
    public var options: [String: String]

    public init(seed: MatchSeed, seats: Int, options: [String: String] = [:]) {
        self.seed = seed
        self.seats = seats
        self.options = options
    }
}

/// How a match ended.
public enum MatchResult: Codable, Equatable {
    case win(Seat)
    case draw
}

/// Whose move it is, or how the match ended.
public enum MatchPhase: Equatable {
    case turn(Seat)
    case finished(MatchResult)

    public var activeSeat: Seat? { if case .turn(let s) = self { return s } else { return nil } }
    public var isFinished: Bool { if case .finished = self { return true } else { return false } }
    public var result: MatchResult? { if case .finished(let r) = self { return r } else { return nil } }
}

/// Result of validating a move.
public enum MoveCheck: Equatable {
    case ok
    case illegal(String)
    public var isOK: Bool { self == .ok }
}

/// What the shared HUD and the message bubble show. One line per seat.
public struct Scoreboard: Equatable {
    public struct Line: Equatable {
        /// Big number/text, e.g. "7", "Solids", "301".
        public var score: String
        /// Small text under it, e.g. "3 left", "2 darts". Optional.
        public var detail: String?
        public init(score: String, detail: String? = nil) { self.score = score; self.detail = detail }
    }
    public var lines: [Line]
    /// Short global status, e.g. "Round 2 of 2". Optional.
    public var status: String?
    public init(lines: [Line], status: String? = nil) { self.lines = lines; self.status = status }
}

/// THE RULES OF ONE GAME. Pure, deterministic, UI-free.
///
/// Implement this as an `enum` (no instances) with nested `State` and `Move` structs.
/// The core uses it to: start matches, verify every move a friend sends (anti-cheat), replay turns,
/// fill the HUD/message bubble, and run automated tests with your bot.
///
/// Contract (checked by `GameContractTests` for every game automatically):
///  - `apply` is a pure function of its inputs: same state + same move => same result, on every device.
///    No clocks, no `random()`, no globals, no OS math library calls (`sin`, `atan2`...) for anything
///    that affects the outcome — use `SeededRandom` and `DetMath`.
///  - `validate` must reject anything a hacked client could send that a real player could not
///    (out-of-range inputs, moving out of turn, moving when the game is over...).
///  - Outcomes (made baskets, darts scores, potted balls) are COMPUTED in `apply` from the player's
///    raw input (swipe, aim, power). Never put an outcome in the Move.
///  - A bot playing every seat must always finish the match (tests run hundreds of bot games).
public protocol GameRules {
    associatedtype State: Codable & Equatable
    associatedtype Move: Codable & Equatable

    /// Initial state for a new match.
    static func newMatch(_ setup: MatchSetup) -> State

    /// Is `move` by `seat` legal in `state`? The core only calls this when `phase(of:)` is `.turn(seat)`.
    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck

    /// The state after `move`. Only called with moves that passed `validate`.
    static func apply(_ move: Move, by seat: Seat, to state: State) -> State

    /// Whose turn it is / final result. A "turn" may contain several moves (e.g. 5 shots): the
    /// core keeps the same player going until this returns a different seat or `.finished`.
    static func phase(of state: State) -> MatchPhase

    /// Scores for the shared HUD and the message bubble.
    static func scoreboard(of state: State) -> Scoreboard

    /// A reasonable move for `seat` (used by tests, the Lab's autoplay and future single-player).
    /// Must always return a move that passes `validate`.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move

    /// A short string that changes whenever the match outcome-relevant state changes. The sender
    /// puts its hash in the message; the receiver recomputes it to detect tampering/divergence.
    /// Default: phase + scoreboard. Override to include more (e.g. ball positions).
    /// Heavy, outcome-free data (e.g. a photo thumbnail) may be dropped from moves that every player has already
    /// received: the core sends `wireCompacted(move)` for moves from EARLIER messages and the full move only for
    /// the turn being sent. Rules must not depend on the stripped data (receivers cache it when it first arrives).
    /// Default: unchanged.
    static func wireCompacted(_ move: Move) -> Move
    static func fingerprint(of state: State) -> String

    /// LIVE games only (`GameDescriptor.live`, docs/specs/LIVE_PLAY.md §3): the move the core enters FOR `seat` when it
    /// ran out of time and `claimedBy` (another seat) takes over. It is an ordinary entry `SeatedMove(seat: seat, ...)`:
    /// `validate(_, by: seat)` must accept it whenever it's `seat`'s turn, and `apply` decides what a timeout does
    /// (draw / pass / strikes / removal). Encode the claimant in the move. Default nil = this game has no timeouts.
    static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move?
    /// True for moves made by `timeoutMove` (the core checks their timestamp + claimant, and lets other players enter
    /// them for your seat). Default false.
    static func isTimeout(_ move: Move) -> Bool
}

extension GameRules {
    public static func wireCompacted(_ move: Move) -> Move { move }
    public static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move? { nil }
    public static func isTimeout(_ move: Move) -> Bool { false }

    public static func fingerprint(of state: State) -> String {
        let board = scoreboard(of: state)
        var s = "\(phase(of: state))|"
        for line in board.lines { s += line.score + "/" + (line.detail ?? "") + ";" }
        s += board.status ?? ""
        return s
    }
}
