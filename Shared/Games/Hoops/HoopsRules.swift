import Foundation

/// Hoops — basketball shootout.
///
/// Match: 2 seats. A turn = 5 balls (3 in overtime). Order: seat 0 R1, seat 1 R1, seat 0 R2, seat 1 R2.
/// Round 1: static hoop. Round 2+: the hoop slides side to side (`HoopsHoopMotion`, from seed + round + ball).
/// Tied after round 2 -> up to 3 sudden-death overtime rounds of 3 balls (moving hoop), then a draw.
/// A make = 1 point; a swish (no rim/board contact) is only flair.
///
/// Files:
///   HoopsRules.swift    State, Move, validate/apply/phase/scoreboard/bot
///   HoopsPhysics.swift  deterministic 3D shot simulation + swipe -> launch mapping (used by apply AND the stage)
///   HoopsGame.swift     plugin: descriptor + icon
///   HoopsStage.swift    SpriteKit rendering + touch input
enum HoopsRules: GameRules {
    static let regulationRounds = 2
    static let maxOvertimeRounds = 3
    static var lastRound: Int { regulationRounds + maxOvertimeRounds }

    /// Balls per turn in round `r` (1-based).
    static func balls(inRound r: Int) -> Int { r <= regulationRounds ? 5 : 3 }
    static func isMoving(round r: Int) -> Bool { r >= 2 }
    static func isOvertime(round r: Int) -> Bool { r > regulationRounds }

    /// Shot results stored in State.
    static let miss = 0, make = 1, swish = 2

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// 1-based. 1...2 regulation, 3...5 overtime.
        var round: Int
        /// Seat currently shooting.
        var shooter: Seat
        /// Balls already shot in the current turn (0 = next shot is the first ball).
        var ball: Int
        /// Total points per seat.
        var scores: [Int]
        /// Points per round per seat: rounds[seat][round - 1]. A seat's entry is appended when its turn starts.
        var rounds: [[Int]]
        /// Results of the current turn's balls so far (miss/make/swish). Empty at the start of each turn.
        var turn: [Int]
        /// Result of the most recent shot in the match (nil before the first shot).
        var last: Int?
        /// Total shots taken in the match.
        var shots: Int
        var result: MatchResult?
    }

    /// ONE flick of the ball (raw input). Distances are in 1/1000 of the SCENE HEIGHT (fair across phone sizes).
    struct Move: Codable, Equatable {
        /// Horizontal swipe displacement, + = right. -1500...1500.
        var sx: Int
        /// Vertical swipe displacement, + = up. 30...1100.
        var sy: Int
        /// Swipe duration in milliseconds. 40...1500.
        var ms: Int
        /// Release tick (60 Hz) since the ball became ready — places the moving hoop. 0...1200.
        var t: Int
    }

    // Validation bounds.
    static let sxRange = -1500...1500
    static let syRange = 30...1100
    static let msRange = 40...1500
    static let tRange = 0...1200
    /// Max finger speed: 20 screen heights per second.
    static let maxFlickSpeed = 20

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seed: setup.seed, round: 1, shooter: 0, ball: 0, scores: [0, 0], rounds: [[], []], turn: [],
              last: nil, shots: 0, result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard seat == state.shooter else { return .illegal("not your turn") }
        guard state.round >= 1, state.round <= lastRound, state.ball < balls(inRound: state.round) else {
            return .illegal("bad state")
        }
        guard msRange.contains(move.ms) else { return .illegal("swipe duration out of range") }
        guard syRange.contains(move.sy) else { return .illegal("swipe must go up") }
        guard sxRange.contains(move.sx) else { return .illegal("swipe too wide") }
        guard tRange.contains(move.t) else { return .illegal("release time out of range") }
        let len2 = move.sx * move.sx + move.sy * move.sy
        let maxLen = maxFlickSpeed * move.ms
        guard len2 <= maxLen * maxLen else { return .illegal("faster than a finger") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        let shot = HoopsPhysics.simulate(move, motion: hoopMotion(in: state), full: false)
        let res = shot.made ? (shot.swish ? swish : make) : miss
        if s.ball == 0 {
            while s.rounds[seat].count < s.round { s.rounds[seat].append(0) }
        }
        if shot.made {
            s.scores[seat] += 1
            s.rounds[seat][s.round - 1] += 1
        }
        s.turn.append(res)
        s.last = res
        s.shots += 1
        s.ball += 1
        if s.ball >= balls(inRound: s.round) {
            s.ball = 0
            s.turn = []
            if seat == 0 {
                s.shooter = 1
            } else if s.round >= regulationRounds && s.scores[0] != s.scores[1] {
                s.result = .win(s.scores[0] > s.scores[1] ? 0 : 1)
            } else if s.round >= lastRound {
                s.result = .draw
            } else {
                s.round += 1
                s.shooter = 0
            }
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(state.shooter)
    }

    static func roundLabel(_ r: Int) -> String { isOvertime(round: r) ? "OT\(r - regulationRounds)" : "R\(r)" }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<2).map { seat -> Scoreboard.Line in
            let rs = state.rounds[seat]
            let detail: String
            if state.result == nil && seat == state.shooter && state.ball > 0, let pts = rs.last {
                detail = "\(roundLabel(state.round)) • \(pts)/\(state.ball)"
            } else if state.result == nil && seat == state.shooter {
                detail = roundLabel(state.round)
            } else if let pts = rs.last {
                detail = "\(roundLabel(rs.count)) • \(pts)/\(balls(inRound: rs.count))"
            } else {
                detail = "Up next"
            }
            return Scoreboard.Line(score: "\(state.scores[seat])", detail: detail)
        }
        let status: String
        if state.result != nil {
            status = state.round > regulationRounds ? "Final • \(roundLabel(state.round))" : "Final"
        } else if isOvertime(round: state.round) {
            status = "Overtime \(state.round - regulationRounds) • Ball \(state.ball + 1)/\(balls(inRound: state.round))"
        } else {
            status = "Round \(state.round) of \(regulationRounds) • Ball \(state.ball + 1)/\(balls(inRound: state.round))"
        }
        return Scoreboard(lines: lines, status: status)
    }

    static func fingerprint(of state: State) -> String {
        let board = scoreboard(of: state)
        var s = "\(phase(of: state))|"
        for line in board.lines { s += line.score + "/" + (line.detail ?? "") + ";" }
        s += (board.status ?? "") + "|\(state.round).\(state.shooter).\(state.ball).\(state.shots)|\(state.turn)|\(state.rounds)"
        return s
    }

    // MARK: Conditions

    /// Hoop motion for the NEXT ball in `state`.
    static func hoopMotion(in state: State) -> HoopsHoopMotion {
        hoopMotion(seed: state.seed, round: state.round, ball: state.ball)
    }

    /// Same for both seats (fair): depends on seed + round + ball index only.
    static func hoopMotion(seed: MatchSeed, round: Int, ball: Int) -> HoopsHoopMotion {
        guard isMoving(round: round) else { return .still }
        var rng = SeededRandom(seed: seed, stream: 0x484F_4F50 &+ UInt64(round * 16 + ball))
        let extra = Double(round - regulationRounds)
        let amplitude = min(0.75, 0.55 + 0.1 * rng.unit() + 0.04 * extra)
        let period = rng.int(in: 165...195) - 8 * (round - regulationRounds)
        let phase = rng.double(0, DetMath.twoPi)
        return HoopsHoopMotion(amplitude: amplitude, periodTicks: period, phase: phase)
    }

    // MARK: Bot

    /// Bot skill: noise on the flick (relative power) and sideways aim (m at the rim).
    static let botPowerNoise = 0.14
    static let botAimNoiseStill = 0.06
    static let botAimNoiseMoving = 0.11

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let motion = hoopMotion(in: state)
        let t = motion.isMoving ? rng.int(in: 20...220) : rng.int(in: 20...80)
        let start = Double(t) / 60

        // 1. Where will the hoop be when the ball arrives? (iterate on the flight time)
        var lateral = 0.0
        for _ in 0..<3 {
            let dxz = (lateral * lateral + HoopsPhysics.rimZ * HoopsPhysics.rimZ).squareRoot()
            let v = HoopsPhysics.idealSpeed(distance: dxz + HoopsPhysics.aimDepth)
            let flight = dxz / (v * HoopsPhysics.cosElevation)
            lateral = motion.x(at: start + flight)
        }

        // 2. Search noise-free flicks around that aim with the real simulator; prefer swishes.
        var best: (p: Double, l: Double)? = nil
        var bestScore = -1
        search: for dl in [0.0, -0.03, 0.03, -0.06, 0.06] {
            for p in [1.0, 0.97, 1.03] {
                let shot = HoopsPhysics.simulate(velocity: HoopsPhysics.launchVelocity(power: p, lateral: lateral + dl),
                                                 startTime: start, motion: motion, full: false)
                let score = shot.made ? (shot.swish ? 2 : 1) : 0
                if score > bestScore { bestScore = score; best = (p, lateral + dl) }
                if score == 2 { break search }
            }
        }
        let aim = best ?? (1.0, lateral)

        // 3. Human error.
        let aimNoise = motion.isMoving ? botAimNoiseMoving : botAimNoiseStill
        let p = max(0.4, aim.p * (1 + botPowerNoise * gaussian(&rng)))
        let l = aim.l + aimNoise * gaussian(&rng)
        let move = swipe(power: p, lateral: l, ms: rng.int(in: 120...260), t: t)
        if validate(move, by: seat, in: state).isOK { return move }
        return Move(sx: 0, sy: 300, ms: 125, t: t)
    }

    /// The swipe that produces power `p` and lateral aim `l` (inverse of the input mapping).
    static func swipe(power p: Double, lateral l: Double, ms: Int, t: Int) -> Move {
        let ratio = HoopsPhysics.swipeRatio(forLateral: l)
        let len = p * HoopsPhysics.idealFlick * Double(ms)          // in 1/1000 screen heights
        let sy = len / (1 + ratio * ratio).squareRoot()
        let syQ = min(syRange.upperBound, max(syRange.lowerBound, Fixed.q(sy, 1)))
        let sxQ = min(sxRange.upperBound, max(sxRange.lowerBound, Fixed.q(ratio * Double(syQ), 1)))
        return Move(sx: sxQ, sy: syQ, ms: ms, t: t)
    }

    /// Approximately normal noise (Irwin–Hall, 4 uniforms) — no OS math.
    static func gaussian(_ rng: inout SeededRandom) -> Double {
        (rng.unit() + rng.unit() + rng.unit() + rng.unit() - 2) * 1.7320508075688772
    }
}
