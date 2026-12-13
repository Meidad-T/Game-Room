import Foundation

/// Cup Pong — throw ping-pong balls into your friend's cups.
///
/// Match: 2 seats, each with a 6-cup rack (3-2-1 pyramid) at their end of the table. A turn = 3 balls thrown at
/// the OPPONENT's rack; a ball that drops into a cup removes it. First to clear all 6 of the opponent's cups wins.
/// Re-rack (automatic, deterministic): 3 cups left -> small triangle, 2 -> side by side, 1 -> single centered cup.
/// Safety cap: after `maxTurns` turns each, more cups made wins (equal = draw).
///
/// Files:
///   CupPongRules.swift    State, Move, validate/apply/phase/scoreboard/bot
///   CupPongPhysics.swift  deterministic 3D throw simulation + flick -> launch mapping (used by apply AND the stage)
///   CupPongGame.swift     plugin: descriptor + icon
///   CupPongStage.swift    SpriteKit rendering + flick input
///   CupPongArt.swift      camera + flat "dusk & calm" art
enum CupPongRules: GameRules {
    typealias P = CupPongPhysics

    static let ballsPerTurn = 3
    static let maxTurns = 15
    static let fullRack = [0, 1, 2, 3, 4, 5]
    /// Result code of a missed ball in `State.turn` (a made ball stores the cup's slot).
    static let miss = -1

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// racks[seat] = slots of the cups still standing at seat's end (the OTHER seat throws at them).
        var racks: [[Int]]
        /// Seat currently throwing.
        var thrower: Seat
        /// Balls already thrown this turn (0 = next ball is the first).
        var ball: Int
        /// Completed turns per seat.
        var turns: [Int]
        /// Results of this turn's balls so far: `miss` or the slot of the cup made. Empty at the start of a turn.
        var turn: [Int]
        /// Total balls thrown in the match.
        var throwsMade: Int
        var result: MatchResult?
    }

    /// ONE flick of the ball (raw input). Distances in 1/1000 of the SCENE HEIGHT (fair across phone sizes).
    struct Move: Codable, Equatable {
        /// Sideways flick displacement over the release window, + = right. -1500...1500.
        var sx: Int
        /// Upward flick displacement over the release window. 30...1100.
        var sy: Int
        /// Release window in milliseconds (the stage always sends 80). 40...1500.
        var ms: Int
    }

    static let sxRange = -1500...1500
    static let syRange = 30...1100
    static let msRange = 40...1500
    /// Max finger speed: 20 screen heights per second.
    static let maxFlickSpeed = 20

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seed: setup.seed, racks: [fullRack, fullRack], thrower: 0, ball: 0, turns: [0, 0], turn: [],
              throwsMade: 0, result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard seat == state.thrower, seat == 0 || seat == 1 else { return .illegal("not your turn") }
        guard state.ball >= 0, state.ball < ballsPerTurn, state.racks.count == 2, !state.racks[1 - seat].isEmpty else {
            return .illegal("bad state")
        }
        guard msRange.contains(move.ms) else { return .illegal("flick duration out of range") }
        guard syRange.contains(move.sy) else { return .illegal("flick must go up") }
        guard sxRange.contains(move.sx) else { return .illegal("flick too wide") }
        // Safe: every factor is bounded above.
        let len2 = move.sx * move.sx + move.sy * move.sy
        let maxLen = maxFlickSpeed * move.ms
        guard len2 <= maxLen * maxLen else { return .illegal("faster than a finger") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        let target = 1 - seat
        let shot = P.simulate(move, cups: spots(s.racks[target]), full: false)
        var res = miss
        if shot.made, let slot = shot.slot, let i = s.racks[target].firstIndex(of: slot) {
            s.racks[target].remove(at: i)
            s.racks[target] = rerack(s.racks[target])
            res = slot
        }
        s.turn.append(res)
        s.throwsMade += 1
        s.ball += 1
        if s.racks[target].isEmpty {
            s.result = .win(seat)
            s.turns[seat] += 1
            return s
        }
        if s.ball >= ballsPerTurn {
            s.ball = 0
            s.turn = []
            s.turns[seat] += 1
            if seat == 1 && s.turns[1] >= maxTurns {
                let m0 = made(by: 0, in: s), m1 = made(by: 1, in: s)
                s.result = m0 == m1 ? .draw : .win(m0 > m1 ? 0 : 1)
            } else {
                s.thrower = target
            }
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(state.thrower)
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<2).map { seat -> Scoreboard.Line in
            let n = state.racks[seat].count
            let m = made(by: seat, in: state)
            return Scoreboard.Line(score: n == 1 ? "1 cup" : "\(n) cups", detail: m > 0 ? "\(m) made" : nil)
        }
        let status: String
        if state.result != nil {
            status = "Final"
        } else if state.turns.indices.contains(state.thrower) && state.turns[state.thrower] == maxTurns - 1 {
            status = "Last turn • Ball \(state.ball + 1) of \(ballsPerTurn)"
        } else {
            status = "Ball \(state.ball + 1) of \(ballsPerTurn)"
        }
        return Scoreboard(lines: lines, status: status)
    }

    static func fingerprint(of state: State) -> String {
        let board = scoreboard(of: state)
        var s = "\(phase(of: state))|"
        for line in board.lines { s += line.score + "/" + (line.detail ?? "") + ";" }
        s += (board.status ?? "") + "|\(state.racks)|\(state.thrower).\(state.ball).\(state.turns).\(state.throwsMade)|\(state.turn)"
        return s
    }

    // MARK: Helpers

    /// Cups `seat` has made (= cups missing from the opponent's rack).
    static func made(by seat: Seat, in state: State) -> Int { fullRack.count - state.racks[1 - seat].count }

    static func spots(_ rack: [Int]) -> [CupPongCupSpot] { rack.map(P.spot) }

    /// Deterministic re-rack: 3 cups -> triangle (2 back, 1 front), 2 -> side by side, 1 -> single, all centered.
    static func rerack(_ rack: [Int]) -> [Int] {
        switch rack.count {
        case 3: return [10, 11, 12]
        case 2: return [20, 21]
        case 1: return [30]
        default: return rack
        }
    }

    // MARK: Bot

    /// Bot skill: relative power noise and stroke-direction noise (sx/sy ratio ≈ radians).
    static let botPowerNoise = 0.2
    static let botRatioNoise = 0.11

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let rack = state.racks.count == 2 ? state.racks[1 - seat] : []
        let ms = 80
        guard !rack.isEmpty else { return Move(sx: 0, sy: 240, ms: ms) }
        // Aim at a remaining cup (front cups a little more often).
        let target = P.spot(rng.pick(rack))
        let p = P.power(forTargetZ: target.z) * max(0.3, 1 + botPowerNoise * gaussian(&rng))
        let ratio = target.x / P.lateralGain + botRatioNoise * gaussian(&rng)
        let move = flick(power: p, ratio: ratio, ms: ms)
        if validate(move, by: seat, in: state).isOK { return move }
        return Move(sx: 0, sy: 240, ms: ms)
    }

    /// The flick (in move units) for power `p` and stroke ratio sx/sy (inverse of the input mapping).
    static func flick(power p: Double, ratio: Double, ms: Int) -> Move {
        let r = DetMath.clamp(ratio, -P.maxSwipeRatio, P.maxSwipeRatio)
        let len = p * P.idealFlick * Double(ms)          // in 1/1000 screen heights
        let sy = len / (1 + r * r).squareRoot()
        let syQ = min(syRange.upperBound, max(syRange.lowerBound, Fixed.q(sy, 1)))
        let sxQ = min(sxRange.upperBound, max(sxRange.lowerBound, Fixed.q(r * Double(syQ), 1)))
        return Move(sx: sxQ, sy: syQ, ms: ms)
    }

    /// The flick that aims the landing point at (x, z) on the rim plane.
    static func flick(toward x: Double, _ z: Double, ms: Int = 80) -> Move {
        flick(power: P.power(forTargetZ: z), ratio: x / P.lateralGain, ms: ms)
    }

    /// Approximately normal noise (Irwin–Hall, 4 uniforms) — no OS math.
    static func gaussian(_ rng: inout SeededRandom) -> Double {
        (rng.unit() + rng.unit() + rng.unit() + rng.unit() - 2) * 1.7320508075688772
    }
}
