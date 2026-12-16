import Foundation

/// Burrow Bop — an arcade "bop the mole" duel. Two 20-second rounds each: Round 1 "Easy", Round 2 "Frenzy".
///
/// Turn order (like Color Contest): R1 seat 0, R1 seat 1, R2 seat 1, R2 seat 0 — every step is ONE 20 s round = ONE
/// Move. After the 4th step the higher total wins; equal totals = draw.
///
/// The mole schedule of a (round, seat) is a pure function of the match seed (`schedule`). Both seats get the same
/// COUNTS per round (pops, gold, sleepy) and the same timing distribution, but their own holes and times, so the
/// friend's replay can't be memorised.
///
/// The Move is the raw input of the round: the taps (`t` = ms since the round started, `h` = which hole the finger
/// touched). `apply` decides what each tap hit (`Play.tap`, the SAME helper the stage uses live), so a client can't
/// claim hits its taps didn't earn. A tap only counts from `reactionMs` after a mole starts to rise (human reaction
/// floor) until `lateGraceMs` after it starts to duck.
enum BurrowBopRules: GameRules {
    static let holeCount = 6
    static let roundMs = 20_000
    static let maxTaps = 160
    /// Minimum gap between any two taps (two thumbs) and between two taps on the same hole.
    static let minTapGapMs = 25
    static let sameHoleGapMs = 60
    /// A tap earlier than this after a mole starts rising is a miss (no human reacts faster).
    static let reactionMs = 90
    /// A tap this long after the mole starts ducking still counts.
    static let lateGraceMs = 60
    /// Rest between two pops of the same hole (the duck animation has to finish).
    static let holeRestMs = 150
    static let roundCount = 2
    static let stepCount = 4

    /// (round, seat) of each step.
    static let order: [(round: Int, seat: Seat)] = [(0, 0), (0, 1), (1, 1), (1, 0)]

    enum Kind: Int {
        case normal, gold, decoy
        var value: Int {
            switch self {
            case .normal: return 1
            case .gold: return 3
            case .decoy: return -2
            }
        }
    }

    /// One mole: rises at `upMs` (ms since the round started), starts ducking at `downMs`.
    struct Pop: Equatable {
        let hole: Int
        let upMs: Int
        let downMs: Int
        let kind: Kind
    }

    /// Outcome of one round of one player.
    struct Tally: Codable, Equatable {
        var score = 0
        var hits = 0
        var golds = 0
        var decoys = 0
        var taps = 0
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Index into `order` of the next move (4 = all rounds played).
        var step: Int
        /// tallies[round][seat]; nil = not played yet.
        var tallies: [[Tally?]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this round belongs to (must equal `State.step`).
        var r: Int
        /// Tap times, ms since the round started, strictly ascending, 0...20000.
        var t: [Int]
        /// Hole index (0...5) of each tap: 0-2 back row left to right, 3-5 front row.
        var h: [Int]
    }

    // MARK: Rules

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seed: setup.seed, step: 0, tallies: Array(repeating: [nil, nil], count: roundCount), result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard state.step >= 0, state.step < stepCount else { return .illegal("no more rounds") }
        guard seat == order[state.step].seat else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        guard move.t.count == move.h.count else { return .illegal("taps don't match") }
        guard move.t.count <= maxTaps else { return .illegal("too many taps") }
        var last: Int?
        var lastOnHole = [Int?](repeating: nil, count: holeCount)
        for i in move.t.indices {
            let t = move.t[i], h = move.h[i]
            guard t >= 0, t <= roundMs else { return .illegal("tap time out of range") }
            guard h >= 0, h < holeCount else { return .illegal("no such hole") }
            // Both values are inside 0...20000 here, so the differences can't overflow.
            if let l = last, t - l < minTapGapMs { return .illegal("taps too fast") }
            if let l = lastOnHole[h], t - l < sameHoleGapMs { return .illegal("taps too fast on one hole") }
            last = t
            lastOnHole[h] = t
        }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard s.result == nil, s.step >= 0, s.step < stepCount, seat == order[s.step].seat,
              move.t.count == move.h.count else { return s }
        let round = order[s.step].round
        guard s.tallies.count == roundCount, s.tallies[round].count == 2 else { return s }
        s.tallies[round][seat] = tally(of: move, pops: schedule(seed: s.seed, round: round, seat: seat))
        s.step += 1
        if s.step >= stepCount {
            let a = total(s, seat: 0), b = total(s, seat: 1)
            s.result = a == b ? .draw : .win(a > b ? 0 : 1)
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        guard state.step >= 0, state.step < stepCount else { return .finished(.draw) }
        return .turn(order[state.step].seat)
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<2).map { seat -> Scoreboard.Line in
            let parts = (0..<roundCount).compactMap { r in tally(state, round: r, seat: seat).map { "R\(r + 1) \($0.score)" } }
            return Scoreboard.Line(score: "\(total(state, seat: seat))", detail: parts.isEmpty ? nil : parts.joined(separator: " · "))
        }
        guard state.result == nil, state.step >= 0, state.step < stepCount else { return Scoreboard(lines: lines, status: "Game over") }
        return Scoreboard(lines: lines, status: roundTitle(order[state.step].round))
    }

    static func fingerprint(of state: State) -> String {
        var s = "\(phase(of: state))|\(state.step)|"
        for round in state.tallies {
            s += round.map { $0.map { "\($0.score)/\($0.hits)/\($0.golds)/\($0.decoys)/\($0.taps)" } ?? "-" }
                .joined(separator: ",") + ";"
        }
        return s
    }

    /// A plausible player: hits ~65-80 % of the good moles with a 220-480 ms reaction, mostly leaves the sleepy ones
    /// alone, and now and then taps an empty hole. Always valid (built through `TapLog`, the stage's own filter).
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = max(0, min(stepCount - 1, state.step))
        let pops = schedule(seed: state.seed, round: order[step].round, seat: seat)
        let skill = rng.double(0.65, 0.8)
        var planned: [(t: Int, h: Int)] = []
        for p in pops {
            if p.kind == .decoy {
                if rng.chance(0.12) { planned.append((p.upMs + rng.int(in: 200...420), p.hole)) }
            } else if rng.chance(skill) {
                planned.append((p.upMs + rng.int(in: 220...480), p.hole))
            }
            if rng.chance(0.08) { planned.append((p.upMs + rng.int(in: 0...600), rng.int(holeCount))) }
        }
        planned.sort { $0.t != $1.t ? $0.t < $1.t : $0.h < $1.h }
        var log = TapLog()
        for p in planned { _ = log.add(t: p.t, hole: p.h) }
        return Move(r: step, t: log.t, h: log.h)
    }

    // MARK: Scoring (shared with the stage)

    /// Live scorer: feed taps in order. The stage uses this during play and replays, `apply` uses it for the
    /// verdict, so the live score always equals the rules' score.
    struct Play {
        let pops: [Pop]
        private(set) var bopped: [Bool]
        private(set) var tally = Tally()

        init(pops: [Pop]) {
            self.pops = pops
            bopped = Array(repeating: false, count: pops.count)
        }

        /// Index of the pop this tap bops (and books it), or nil for a miss.
        @discardableResult
        mutating func tap(t: Int, hole: Int) -> Int? {
            tally.taps += 1
            guard let i = BurrowBopRules.target(t: t, hole: hole, pops: pops, bopped: bopped) else { return nil }
            bopped[i] = true
            let kind = pops[i].kind
            tally.score += kind.value
            switch kind {
            case .normal: tally.hits += 1
            case .gold: tally.hits += 1; tally.golds += 1
            case .decoy: tally.decoys += 1
            }
            return i
        }
    }

    /// The pop a tap at `t` on `hole` lands on, or nil. Same-hole pops never overlap (rest >= 150 ms > the windows).
    static func target(t: Int, hole: Int, pops: [Pop], bopped: [Bool]) -> Int? {
        for (i, p) in pops.enumerated() where p.hole == hole && i < bopped.count && !bopped[i] {
            if t >= p.upMs + reactionMs && t <= p.downMs + lateGraceMs { return i }
        }
        return nil
    }

    static func tally(of move: Move, pops: [Pop]) -> Tally {
        var play = Play(pops: pops)
        for i in 0..<min(move.t.count, move.h.count) { play.tap(t: move.t[i], hole: move.h[i]) }
        return play.tally
    }

    /// Builds a valid tap list from raw taps in time order (shared by the stage and the bot): a tap closer than
    /// 25 ms to the previous one (two thumbs in the same frame) is nudged later, a repeat on the same hole within
    /// 60 ms or anything past the round / the tap cap is dropped. Returns the recorded time, or nil if dropped.
    struct TapLog: Equatable {
        private(set) var t: [Int] = []
        private(set) var h: [Int] = []

        init() {}
        init(t: [Int], h: [Int]) {
            for i in 0..<min(t.count, h.count) { _ = add(t: t[i], hole: h[i]) }
        }

        mutating func add(t raw: Int, hole: Int) -> Int? {
            guard t.count < BurrowBopRules.maxTaps, hole >= 0, hole < BurrowBopRules.holeCount,
                  raw >= 0, raw <= BurrowBopRules.roundMs else { return nil }
            var at = raw
            if let last = t.last { at = max(at, last + BurrowBopRules.minTapGapMs) }
            guard at <= BurrowBopRules.roundMs else { return nil }
            if let j = h.lastIndex(of: hole), at - t[j] < BurrowBopRules.sameHoleGapMs { return nil }
            t.append(at)
            h.append(hole)
            return at
        }

        var move: (t: [Int], h: [Int]) { (t, h) }
    }

    // MARK: Mole schedule

    struct Profile {
        /// Moles per wave (shuffled); the sum is the pop count.
        let waves: [Int]
        let golds: Int
        let decoys: Int
        let upMin: Int
        let upMax: Int
        let firstStart: Int
        let lastStart: Int
        let jitter: Int
        /// Waves come faster toward the end.
        let ramp: Bool
        /// Most moles up at the same moment.
        let maxTogether: Int
    }

    static func profile(round: Int) -> Profile {
        if round <= 0 {
            // Easy: 16 single moles, ~1.2 s apart, up 0.9-1.25 s (gold 3/4 of that).
            return Profile(waves: Array(repeating: 1, count: 16), golds: 2, decoys: 0, upMin: 900, upMax: 1250,
                           firstStart: 900, lastStart: roundMs - 150 - 1250, jitter: 120, ramp: false, maxTogether: 2)
        }
        // Frenzy: 32 moles in 16 waves of 1-3, up 0.45-0.75 s, waves accelerate (~1.5 s -> ~0.9 s apart).
        let waves = Array(repeating: 1, count: 4) + Array(repeating: 2, count: 8) + Array(repeating: 3, count: 4)
        return Profile(waves: waves, golds: 4, decoys: 3, upMin: 450, upMax: 750,
                       firstStart: 600, lastStart: roundMs - 150 - 900 - 180, jitter: 100, ramp: true, maxTogether: 3)
    }

    /// The moles of one round of one seat, sorted by rise time. Pure function of the seed.
    static func schedule(seed: MatchSeed, round: Int, seat: Seat) -> [Pop] {
        let r = round <= 0 ? 0 : 1
        let s = seat == 0 ? 0 : 1
        var rng = SeededRandom(seed: seed, stream: UInt64(0xB0B0 + r * 16 + s))
        let pf = profile(round: r)
        var sizes = pf.waves
        rng.shuffle(&sizes)
        let count = sizes.reduce(0, +)
        // Which pops are gold / sleepy (never the very first one).
        var picks = Array(1..<count)
        rng.shuffle(&picks)
        var kinds = [Kind](repeating: .normal, count: count)
        for i in picks.prefix(pf.golds) { kinds[i] = .gold }
        for i in picks.dropFirst(pf.golds).prefix(pf.decoys) { kinds[i] = .decoy }

        var lastDown = [Int](repeating: -10_000, count: holeCount)
        var previous: [Int] = []
        var pops: [Pop] = []
        var lastUp = 0
        let n = max(1, sizes.count - 1)
        let span = pf.lastStart - pf.firstStart
        for (w, size) in sizes.enumerated() {
            // Integer easing: ramp = 1.25u - 0.25u^2 (gaps shrink), else linear.
            let base = pf.firstStart + (pf.ramp ? span * (5 * w * n - w * w) / (4 * n * n) : span * w / n)
            var up = max(pf.firstStart, min(pf.lastStart, base + rng.int(in: -pf.jitter...pf.jitter)))
            var wave: [Int] = []
            for j in 0..<size {
                if j > 0 { up += rng.int(in: 40...90) }
                // Rise times never go backwards, so the "up at once" cap below sees every earlier mole.
                up = max(up, lastUp)
                while true {
                    let upNow = pops.filter { $0.upMs <= up && up < $0.downMs }
                    guard upNow.count >= pf.maxTogether, let first = upNow.map(\.downMs).min() else { break }
                    up = first + 30
                }
                let kind = kinds[pops.count]
                var dur = rng.int(in: pf.upMin...pf.upMax)
                if kind == .gold { dur = dur * 3 / 4 } else if kind == .decoy { dur += 150 }
                var free = (0..<holeCount).filter { lastDown[$0] + holeRestMs <= up }
                let fresh = free.filter { !previous.contains($0) }
                if !fresh.isEmpty { free = fresh }
                let hole: Int
                if free.isEmpty {
                    // Never happens with these profiles (tests check it); stay valid anyway.
                    hole = (0..<holeCount).min { lastDown[$0] < lastDown[$1] } ?? 0
                    up = lastDown[hole] + holeRestMs
                } else {
                    hole = rng.pick(free)
                }
                lastUp = up
                let down = max(up + 200, min(up + dur, roundMs - 100))
                pops.append(Pop(hole: hole, upMs: up, downMs: down, kind: kind))
                lastDown[hole] = down
                wave.append(hole)
            }
            previous = wave
        }
        pops.sort { $0.upMs != $1.upMs ? $0.upMs < $1.upMs : $0.hole < $1.hole }
        return pops
    }

    // MARK: Helpers

    static func tally(_ state: State, round: Int, seat: Seat) -> Tally? {
        guard round >= 0, round < state.tallies.count, seat >= 0, seat < state.tallies[round].count else { return nil }
        return state.tallies[round][seat]
    }

    static func total(_ state: State, seat: Seat) -> Int {
        (0..<roundCount).reduce(0) { $0 + (tally(state, round: $1, seat: seat)?.score ?? 0) }
    }

    static func roundTitle(_ round: Int) -> String { round <= 0 ? "Round 1 · Easy" : "Round 2 · Frenzy" }

    /// (round, seat) of `step`, clamped (display helper).
    static func slot(_ step: Int) -> (round: Int, seat: Seat) { order[max(0, min(stepCount - 1, step))] }
}
