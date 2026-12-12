import Foundation

/// Four in a Row — the reference game. Read this folder first when adding a game.
///
/// Files:
///   FourInARowRules.swift   pure rules (State, Move, validate/apply/phase/scoreboard/bot)
///   FourInARowGame.swift    the plugin: descriptor + icon + which stage to use
///   FourInARowStage.swift   SpriteKit rendering + touch input
enum FourInARowRules: GameRules {
    static let columns = 7
    static let rows = 6

    struct State: Codable, Equatable {
        /// cells[row * columns + column]; row 0 is the BOTTOM row. -1 empty, else seat.
        var cells: [Int]
        var next: Seat
        var result: MatchResult?
        /// Winning cell indices (for the highlight).
        var line: [Int]?
        var moves: Int
    }

    struct Move: Codable, Equatable {
        /// Column 0...6.
        var c: Int
    }

    static func newMatch(_ setup: MatchSetup) -> State {
        State(cells: Array(repeating: -1, count: columns * rows), next: 0, result: nil, line: nil, moves: 0)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard seat == state.next else { return .illegal("not your turn") }
        guard (0..<columns).contains(move.c) else { return .illegal("no such column") }
        guard landingRow(state, move.c) != nil else { return .illegal("column full") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard let row = landingRow(s, move.c) else { return s }
        s.cells[row * columns + move.c] = seat
        s.moves += 1
        if let line = winningLine(s, row: row, col: move.c, seat: seat) {
            s.result = .win(seat)
            s.line = line
        } else if !s.cells.contains(-1) {
            s.result = .draw
        } else {
            s.next = 1 - seat
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(state.next)
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let counts = (0..<2).map { seat in state.cells.filter { $0 == seat }.count }
        return Scoreboard(lines: counts.map { .init(score: "\($0)", detail: "discs") },
                          status: state.result == nil ? "Move \(state.moves + 1)" : "Game over")
    }

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let legal = (0..<columns).filter { landingRow(state, $0) != nil }
        // 1. Win now. 2. Block the opponent. 3. Avoid giving a win. 4. Prefer the center, with noise.
        for c in legal where wins(state, c, seat) { return Move(c: c) }
        for c in legal where wins(state, c, 1 - seat) { return Move(c: c) }
        let safe = legal.filter { c in
            var s = state
            guard let r = landingRow(s, c) else { return false }
            s.cells[r * columns + c] = seat
            return !wins(s, c, 1 - seat)
        }
        let pool = safe.isEmpty ? legal : safe
        let weighted = pool.flatMap { c in Array(repeating: c, count: 4 - abs(3 - c)) }
        return Move(c: rng.pick(weighted))
    }

    // MARK: Helpers

    static func landingRow(_ s: State, _ c: Int) -> Int? {
        for r in 0..<rows where s.cells[r * columns + c] == -1 { return r }
        return nil
    }

    private static func wins(_ s: State, _ c: Int, _ seat: Seat) -> Bool {
        guard let r = landingRow(s, c) else { return false }
        var t = s
        t.cells[r * columns + c] = seat
        return winningLine(t, row: r, col: c, seat: seat) != nil
    }

    static func winningLine(_ s: State, row: Int, col: Int, seat: Seat) -> [Int]? {
        for (dr, dc) in [(0, 1), (1, 0), (1, 1), (1, -1)] {
            var line = [row * columns + col]
            for dir in [1, -1] {
                var r = row + dr * dir, c = col + dc * dir
                while r >= 0, r < rows, c >= 0, c < columns, s.cells[r * columns + c] == seat {
                    line.append(r * columns + c)
                    r += dr * dir; c += dc * dir
                }
            }
            if line.count >= 4 { return line.sorted() }
        }
        return nil
    }
}
