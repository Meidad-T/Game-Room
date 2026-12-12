import Foundation

/// 8 Ball — rules. Pure, deterministic, Foundation only.
///
/// Files:
///   EightBallPhysics.swift  table geometry + deterministic physics (`EightBallPhysics.simulate`)
///   EightBallRules.swift    State / Move / validate / apply / scoreboard (this file)
///   EightBallBot.swift      the bot (ghost-ball aiming)
///   EightBallGame.swift     plugin descriptor + icon
///   EightBallStage.swift    SpriteKit stage
///
/// Ball numbers: 0 = cue, 1...7 solids, 8 = eight ball, 9...15 stripes.
/// Groups: 0 = open table, 1 = solids, 2 = stripes.
enum EightBallRules: GameRules {
    typealias T = EightBallTable

    /// The match is a draw after this many shots (bot matches always end; URLs stay small).
    static let maxShots = 150

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Ball centers in table meters (index = ball number). Pocketed balls keep their last point.
        var pos: [Vec2]
        var on: [Bool]
        /// Seat to shoot next.
        var turn: Seat
        /// Group per seat: 0 open, 1 solids, 2 stripes.
        var group: [Int]
        /// Ball in hand for `turn`: 0 none, 1 anywhere, 2 behind the head string (break).
        var bih: Int
        /// The next shot is the break.
        var isBreak: Bool
        /// Shots taken so far (both seats).
        var shots: Int
        var result: MatchResult?
        /// What happened on the previous shot (for popups).
        var last: EightBallRecap?
    }

    /// One shot = raw input. Aim is a unit vector, power is the stroke strength.
    struct Move: Codable, Equatable {
        /// Aim direction (unit vector) * 10000, in table coordinates (+y = toward the foot rail).
        var dx: Int
        var dy: Int
        /// Power 1...1000 (cue speed = p / 1000 * 6 m/s).
        var p: Int
        /// Ball-in-hand placement of the cue ball, in 1/10 mm (only when the state gives ball in hand).
        var bx: Int? = nil
        var by: Int? = nil
        /// Called pocket 0...5 — required exactly when shooting at the 8 (forbidden otherwise).
        var k: Int? = nil
        /// Top/back spin -100...100 (nil/0 = natural roll, + follow, - draw).
        var s: Int? = nil
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        var rng = SeededRandom(seed: setup.seed, stream: 0x8BA11)
        var pos = [Vec2](repeating: .zero, count: T.ballCount)
        // Rack slots (row, index-in-row); 8 in the middle of row 2, back corners = (4,0) and (4,4).
        var slots: [(Int, Int)] = []
        for r in 0..<5 { for i in 0...r { slots.append((r, i)) } }
        let solid = 1 + rng.int(7), stripe = 9 + rng.int(7)
        let (cornerA, cornerB) = rng.chance(0.5) ? (solid, stripe) : (stripe, solid)
        var rest = (1...15).filter { $0 != 8 && $0 != solid && $0 != stripe }
        rng.shuffle(&rest)
        let gap = 2 * T.ballRadius + 0.0003
        let rowStep = gap * 0.8660254037844386
        var next = 0
        for (r, i) in slots {
            let ball: Int
            if r == 2 && i == 1 { ball = 8 }
            else if r == 4 && i == 0 { ball = cornerA }
            else if r == 4 && i == 4 { ball = cornerB }
            else { ball = rest[next]; next += 1 }
            let x = T.footSpot.x + (Double(i) - Double(r) / 2) * gap + rng.jitter(0.0001)
            let y = T.footSpot.y + Double(r) * rowStep + rng.jitter(0.0001)
            pos[ball] = Vec2(x, y)
        }
        pos[0] = T.headSpot
        return State(seed: setup.seed, pos: pos, on: Array(repeating: true, count: T.ballCount), turn: 0,
                     group: [0, 0], bih: 2, isBreak: true, shots: 0, result: nil, last: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard seat == state.turn, seat >= 0, seat < 2 else { return .illegal("not your turn") }
        // Range checks, not abs(): abs(Int.min) traps and a forged message must never crash the receiver.
        guard (-10_010...10_010).contains(move.dx), (-10_010...10_010).contains(move.dy) else { return .illegal("aim out of range") }
        let len2 = move.dx * move.dx + move.dy * move.dy
        guard len2 >= 9_990 * 9_990, len2 <= 10_010 * 10_010 else { return .illegal("aim is not a unit vector") }
        guard (1...1000).contains(move.p) else { return .illegal("power out of range") }
        if let s = move.s, !(-100...100).contains(s) { return .illegal("spin out of range") }
        switch (move.bx, move.by) {
        case (nil, nil):
            guard state.on[0] else { return .illegal("cue ball must be placed") }
        case (let bx?, let by?):
            guard state.bih != 0 else { return .illegal("no ball in hand") }
            guard (-99_999...99_999).contains(bx), (-99_999...99_999).contains(by) else { return .illegal("placement out of range") }
            if let why = placementProblem(Vec2(Fixed.dq(bx, 10_000), Fixed.dq(by, 10_000)), kitchen: state.bih == 2, in: state) {
                return .illegal(why)
            }
        default:
            return .illegal("placement needs both coordinates")
        }
        if isOnEight(seat, state) {
            guard let k = move.k else { return .illegal("call a pocket for the 8") }
            guard (0..<6).contains(k) else { return .illegal("no such pocket") }
        } else if move.k != nil {
            return .illegal("pocket calls are only for the 8")
        }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        let key = EightBallCacheKey(state: state, move: move, seat: seat)
        if let hit = EightBallApplyCache.shared.get(key) { return hit }
        let next = resolve(move, by: seat, in: state).state
        EightBallApplyCache.shared.put(key, next)
        return next
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(state.turn)
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines: [Scoreboard.Line] = (0..<2).map { seat in
            let g = state.group[seat]
            if g == 0 { return .init(score: "Open", detail: nil) }
            let left = groupBalls(g).filter { state.on[$0] }.count
            return .init(score: g == 1 ? "Solids" : "Stripes", detail: left == 0 ? "On the 8" : "\(left) left")
        }
        let status: String
        if state.result != nil { status = state.last?.note ?? "Game over" }
        else if state.isBreak { status = "Break" }
        else if state.bih != 0 { status = "Ball in hand" }
        else if isOnEight(state.turn, state) { status = "Call your pocket" }
        else if state.group[state.turn] == 0 { status = "Open table" }
        else { status = "Shot \(state.shots + 1)" }
        return Scoreboard(lines: lines, status: status)
    }

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        EightBallBot.move(for: seat, in: state, rng: &rng)
    }

    /// Phase + scoreboard + every ball on the table (to 0.01 mm) + rule flags.
    static func fingerprint(of state: State) -> String {
        let board = scoreboard(of: state)
        var s = "\(phase(of: state))|"
        for line in board.lines { s += line.score + "/" + (line.detail ?? "") + ";" }
        s += (board.status ?? "") + "|\(state.turn),\(state.group),\(state.bih),\(state.isBreak),\(state.shots)|"
        for i in 0..<T.ballCount where state.on[i] {
            s += "\(i):\(Int((state.pos[i].x * 100_000).rounded())),\(Int((state.pos[i].y * 100_000).rounded()));"
        }
        return s
    }

    // MARK: Shot resolution (shared by apply and the stage)

    /// The aim direction of a move as a unit vector (exact same math everywhere).
    static func aim(of move: Move) -> Vec2 {
        let x = Double(move.dx), y = Double(move.dy)
        let l = (x * x + y * y).squareRoot()
        return l > 0 ? Vec2(x / l, y / l) : Vec2(0, 1)
    }

    /// Cue speed in m/s (the break is struck `breakBoost` times harder).
    static func cueSpeed(of move: Move, in state: State) -> Double {
        Double(move.p) / 1000 * EightBallPhysics.maxCueSpeed * (state.isBreak ? EightBallPhysics.breakBoost : 1)
    }

    /// Ball positions right before the strike (ball-in-hand placement applied).
    static func setup(for move: Move, in state: State) -> (pos: [Vec2], on: [Bool]) {
        var pos = state.pos, on = state.on
        if let bx = move.bx, let by = move.by {
            pos[0] = Vec2(Fixed.dq(bx, 10_000), Fixed.dq(by, 10_000))
            on[0] = true
        }
        return (pos, on)
    }

    /// Runs the shot physics for `move` in `state`. The stage calls this with `recordFrames: true`
    /// to animate exactly what `apply` computed.
    static func simulate(_ move: Move, in state: State, recordFrames: Bool) -> EightBallOutcome {
        let (pos, on) = setup(for: move, in: state)
        return EightBallPhysics.simulate(positions: pos, onTable: on, aim: aim(of: move), speed: cueSpeed(of: move, in: state),
                                         spin: EightBallPhysics.spinFactor(move.s), recordFrames: recordFrames)
    }

    /// Physics + rules, uncached. `apply` == `resolve(...).state`.
    static func resolve(_ move: Move, by seat: Seat, in state: State, recordFrames: Bool = false)
        -> (state: State, outcome: EightBallOutcome) {
        let out = simulate(move, in: state, recordFrames: recordFrames)
        var s = state
        let opp = 1 - seat
        let wasBreak = state.isBreak
        let onEight = isOnEight(seat, state)
        let potted = out.pocketed.map(\.ball)
        let objects = potted.filter { $0 != 0 && $0 != 8 }
        let scratch = potted.contains(0)
        let eightPocket = out.pocketed.first(where: { $0.ball == 8 })?.pocket
        s.pos = out.positions
        s.on = out.onTable
        s.shots += 1
        s.isBreak = false

        // Fouls (most important first).
        var foul: String? = nil
        if scratch { foul = "Scratch" }
        else if out.firstContact == nil { foul = "No ball hit" }
        else if let fc = out.firstContact, !wasBreak, !isLegalFirstContact(fc, seat: seat, onEight: onEight, in: state) {
            foul = fc == 8 ? "Hit the 8 first" : "Wrong ball first"
        }
        else if potted.isEmpty && !out.railAfterContact { foul = "No rail after contact" }

        var recap = EightBallRecap(seat: seat, potted: potted.filter { $0 != 0 }, foul: foul, note: nil)

        if let ep = eightPocket {
            if wasBreak {
                s.on[8] = true
                s.pos[8] = freeSpot(near: T.footSpot, towardY: 1, ignoring: 8, pos: s.pos, on: s.on)
                recap.note = "8 re-spotted"
            } else if onEight && foul == nil && ep == move.k {
                s.result = .win(seat)
                recap.note = "8 ball sunk!"
            } else {
                s.result = .win(opp)
                recap.note = !onEight ? "8 ball sunk early" : (foul != nil ? "Foul on the 8" : "8 in the wrong pocket")
            }
        }

        if s.result == nil {
            // First legal pot (not on the break) claims a group.
            if !wasBreak && foul == nil && s.group[seat] == 0, let first = objects.first {
                let g = isSolid(first) ? 1 : 2
                s.group[seat] = g
                s.group[opp] = 3 - g
                recap.note = g == 1 ? "Solids!" : "Stripes!"
            }
            let mine: Bool
            if wasBreak { mine = !objects.isEmpty || eightPocket != nil }
            else if s.group[seat] == 0 { mine = !objects.isEmpty }
            else { mine = objects.contains { inGroup($0, s.group[seat]) } }

            if foul != nil {
                s.turn = opp
                s.bih = 1
                if !s.on[0] {
                    s.on[0] = true
                    s.pos[0] = freeSpot(near: T.headSpot, towardY: -1, ignoring: 0, pos: s.pos, on: s.on)
                }
            } else {
                s.turn = mine ? seat : opp
                s.bih = 0
            }
            if s.shots >= maxShots {
                s.result = .draw
                recap.note = "Shot limit reached"
            }
        }
        recap.continued = s.result == nil && s.turn == seat
        s.last = recap
        return (s, out)
    }

    // MARK: Helpers (public to the stage and bot)

    static func isSolid(_ b: Int) -> Bool { b >= 1 && b <= 7 }
    static func isStripe(_ b: Int) -> Bool { b >= 9 && b <= 15 }
    static func inGroup(_ b: Int, _ g: Int) -> Bool { g == 1 ? isSolid(b) : (g == 2 ? isStripe(b) : (b != 0 && b != 8)) }
    static func groupBalls(_ g: Int) -> [Int] { g == 1 ? Array(1...7) : (g == 2 ? Array(9...15) : (1...15).filter { $0 != 8 }) }

    /// Balls `seat` may legally hit first and pot (not counting the 8).
    static func targets(for seat: Seat, in state: State) -> [Int] {
        groupBalls(state.group[seat]).filter { state.on[$0] }
    }

    /// The seat's group is cleared (or nothing but the 8 is left on an open table): shoot the 8, call a pocket.
    static func isOnEight(_ seat: Seat, _ state: State) -> Bool {
        !state.isBreak && state.on[8] && targets(for: seat, in: state).isEmpty
    }

    static func isLegalFirstContact(_ ball: Int, seat: Seat, onEight: Bool, in state: State) -> Bool {
        if onEight { return ball == 8 }
        return inGroup(ball, state.group[seat])
    }

    /// Why the cue ball can't be placed at `p` (nil = fine). `kitchen` = must stay behind the head string.
    static func placementProblem(_ p: Vec2, kitchen: Bool, in state: State) -> String? {
        let R = T.ballRadius
        guard p.x >= R, p.x <= T.width - R, p.y >= R, p.y <= T.length - R else { return "off the table" }
        if kitchen && p.y > T.headString { return "place it behind the head string" }
        for k in 0..<6 where (p - T.pockets[k]).length < T.pocketRadius[k] + R { return "too close to a pocket" }
        for i in 1..<T.ballCount where state.on[i] && (p - state.pos[i]).length < 2 * R + 0.0002 {
            return "on top of another ball"
        }
        return nil
    }

    /// Aim guide for `state` (optionally with the cue ball at a ball-in-hand spot).
    static func aimPreview(_ state: State, aim: Vec2, cueAt: Vec2? = nil) -> EightBallAimPreview {
        EightBallPhysics.aimPreview(positions: state.pos, onTable: state.on, cue: cueAt ?? state.pos[0], aim: aim.normalized)
    }

    /// Convenience for the stage's legal/illegal tint while dragging the cue ball.
    static func canPlaceCue(at p: Vec2, in state: State) -> Bool {
        state.bih != 0 && placementProblem(p, kitchen: state.bih == 2, in: state) == nil
    }

    /// Nearest free spot to `p` along the long axis (first toward `towardY`, then the other way).
    static func freeSpot(near p: Vec2, towardY: Double, ignoring ball: Int, pos: [Vec2], on: [Bool]) -> Vec2 {
        let R = T.ballRadius
        func free(_ q: Vec2) -> Bool {
            guard q.y >= R, q.y <= T.length - R else { return false }
            for i in 0..<T.ballCount where i != ball && on[i] && (q - pos[i]).length < 2 * R + 0.0005 { return false }
            return true
        }
        for dir in [towardY, -towardY] {
            for step in 0..<2600 {
                let q = Vec2(p.x, p.y + dir * Double(step) * 0.001)
                if q.y < R || q.y > T.length - R { break }
                if free(q) { return q }
            }
        }
        // Practically impossible (table full along the axis): scan sideways.
        for step in 1..<600 {
            for sx in [1.0, -1.0] {
                let q = Vec2(p.x + sx * Double(step) * 0.001, p.y)
                if q.x > R && q.x < T.width - R && free(q) { return q }
            }
        }
        return p
    }
}

/// Summary of the previous shot (for popups / the tray).
struct EightBallRecap: Codable, Equatable {
    var seat: Int
    /// Object balls pocketed (cue excluded), in order.
    var potted: [Int]
    var foul: String?
    var note: String?
    var continued = false
}

// MARK: - Apply cache

/// `apply` is pure, so its results can be memoized. The core replays whole matches whenever a message
/// arrives (and the contract tests do so at every turn); the cache keeps that linear instead of
/// re-simulating every shot again and again. Keys compare full states, so a hit is always exact.
struct EightBallCacheKey: Hashable {
    var state: EightBallRules.State
    var move: EightBallRules.Move
    var seat: Int

    static func == (a: EightBallCacheKey, b: EightBallCacheKey) -> Bool {
        a.seat == b.seat && a.move == b.move && a.state == b.state
    }

    func hash(into h: inout Hasher) {
        h.combine(seat)
        h.combine(move.dx); h.combine(move.dy); h.combine(move.p)
        h.combine(move.bx); h.combine(move.by); h.combine(move.k); h.combine(move.s)
        h.combine(state.seed.value); h.combine(state.shots); h.combine(state.turn)
        for p in state.pos { h.combine(p.x); h.combine(p.y) }
    }
}

final class EightBallApplyCache {
    static let shared = EightBallApplyCache()
    private let lock = NSLock()
    private var map: [EightBallCacheKey: EightBallRules.State] = [:]
    var isEnabled = true

    func get(_ k: EightBallCacheKey) -> EightBallRules.State? {
        guard isEnabled else { return nil }
        lock.lock(); defer { lock.unlock() }
        return map[k]
    }

    func put(_ k: EightBallCacheKey, _ s: EightBallRules.State) {
        guard isEnabled else { return }
        lock.lock(); defer { lock.unlock() }
        if map.count >= 600 { map.removeAll(keepingCapacity: true) }
        map[k] = s
    }

    func clear() { lock.lock(); map.removeAll(); lock.unlock() }
}
