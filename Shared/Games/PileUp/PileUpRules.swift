import Foundation

/// The `GameRules` adapter for Pile Up (docs/specs/PILE_UP.md): everything forwards to the pure `PileUpEngine` /
/// `PileUpBot`. Timeouts (docs/specs/LIVE_PLAY.md §3) are `.timeout(claimant:)` moves made FOR the idle seat.
enum PileUpRules: GameRules {
    typealias State = PileUpState
    typealias Move = PileUpAction

    static func newMatch(_ setup: MatchSetup) -> PileUpState {
        PileUpEngine.newGame(seed: setup.seed, seats: setup.seats)
    }

    static func validate(_ move: PileUpAction, by seat: Seat, in state: PileUpState) -> MoveCheck {
        PileUpEngine.validate(move, by: seat, in: state)
    }

    static func apply(_ move: PileUpAction, by seat: Seat, to state: PileUpState) -> PileUpState {
        PileUpEngine.apply(move, by: seat, to: state)
    }

    static func phase(of state: PileUpState) -> MatchPhase { PileUpEngine.phase(state) }

    /// Per seat: "5 cards" / "1 card" / "Out!" (winner) / "Removed". Status: "Player 3's turn · +8 stack 16",
    /// "Player 2 is dumping Sky", "Player 1 won". Seat names are "Player n" (the host shows real names itself).
    static func scoreboard(of s: PileUpState) -> Scoreboard {
        let lines = (0..<s.seats).map { seat -> Scoreboard.Line in
            if s.winner == seat { return .init(score: "Out!") }
            if s.removed[seat] { return .init(score: "Removed") }
            let n = s.hands[seat].count
            return .init(score: n == 1 ? "1 card" : "\(n) cards")
        }
        return Scoreboard(lines: lines, status: status(of: s))
    }

    static func status(of s: PileUpState, names: [String] = []) -> String {
        func name(_ seat: Seat) -> String { seat < names.count ? names[seat] : "Player \(seat + 1)" }
        if let w = s.winner { return "\(name(w)) won" }
        if let d = s.dump { return "\(name(s.turn)) is dumping \(PileUpArt.colorNames[d.color])" }
        if s.pick != nil { return "\(name(s.turn)) picks a color" }
        if s.stack > 0 { return "\(name(s.turn))'s turn · +\(s.stackTop) stack \(s.stack)" }
        return "\(name(s.turn))'s turn"
    }

    static func botMove(for seat: Seat, in state: PileUpState, rng: inout SeededRandom) -> PileUpAction {
        PileUpBot.action(for: seat, in: state, rng: &rng)
    }

    static func timeoutMove(for seat: Seat, claimedBy: Seat) -> PileUpAction? { .timeout(claimant: claimedBy) }

    static func isTimeout(_ move: PileUpAction) -> Bool { move.isTimeout }

    /// Covers everything hidden or outcome-relevant (hands, both piles in order, turn, direction, color, stack, Dump,
    /// pending pick, strikes, removals, winner): the scoreboard alone would miss card identities.
    static func fingerprint(of s: PileUpState) -> String {
        func ids(_ a: [Int]) -> String { a.map(String.init).joined(separator: ",") }
        var f = "\(phase(of: s))|t\(s.turn)d\(s.direction)c\(s.color)|s\(s.stack),\(s.stackTop),\(s.stackCards)"
        if let d = s.dump { f += "|D\(d.color),\(d.count),\(d.last)" }
        if let p = s.pick { f += "|P\(p)" }
        f += "|k" + ids(s.strikes) + "|r" + s.removed.map { $0 ? "1" : "0" }.joined()
        f += "|R\(s.reshuffles)|a\(s.actions)"
        f += "|h" + s.hands.map(ids).joined(separator: ";")
        f += "|x" + ids(s.discard) + "|y" + ids(s.draw)
        return f
    }
}
