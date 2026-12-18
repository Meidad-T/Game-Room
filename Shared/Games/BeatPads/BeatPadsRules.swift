import Foundation

/// Beat Pads — a rhythm + memory game for two. Six pads (each its own shape, color and pentatonic note) sit in a ring.
/// Every round a short pattern plays ONCE (LISTEN); then, after a 4-beat count-in, the player taps it back: the right
/// pads at the right times. Three rounds, each longer, faster and trickier. Highest total of the three rounds wins.
///
/// Turn order (one Move per turn = one whole round, strict alternation): R1 seat 0, R1 seat 1, R2 seat 0, R2 seat 1,
/// R3 seat 0, R3 seat 1 (`step` 0...5; round = step / 2, seat = step % 2).
///
/// Fairness without memorizing the friend's replay: per round the seed picks ONE rhythm template (the same beat
/// positions and tempo for both seats); each seat gets its OWN pad sequence (always different from the other seat's).
///
/// The Move is the raw input: every tap of the round as {pad, ms since the count-in ended} (the downbeat of note 1).
/// The stage measures the times against the audio clock (self-reported, like every timing game — see NOTES.md); the
/// rules range-check them and compute the score (`align`).
///
/// Scoring (per round): taps are aligned to the expected notes with an ORDER-PRESERVING OPTIMAL ALIGNMENT (a small
/// dynamic program, like a diff): each note matches at most one tap, a match needs the right pad and |Δt| <= 250 ms,
/// and the alignment that gives the best round score wins (ties broken by a fixed rule, so every phone agrees).
/// A matched note scores 100 for |Δt| <= 35 ms, falling linearly to 0 at 220 ms; a missed note (no tap / wrong pad)
/// scores 0. Round score = the notes' mean (rounded) minus 5 per unmatched tap (wrong pad or extra), never below 0.
enum BeatPadsRules: GameRules {
    static let rounds = 3
    static let seats = 2
    static var steps: Int { rounds * seats }
    static let padCount = 6
    /// Tempo per round.
    static let bpm = [90, 105, 120]
    /// Notes per round (= every template's length in that round).
    static let noteCounts = [5, 8, 11]
    /// Pads in play per round (round 1 uses 4 of the 6).
    static let padsInPlay = [4, 6, 6]
    /// |Δt| up to this scores 100.
    static let perfectMs = 35
    /// |Δt| from this on scores 0.
    static let zeroMs = 220
    /// A tap further than this from a note can't match it.
    static let windowMs = 250
    /// Per unmatched tap (wrong pad or extra).
    static let extraPenalty = 5
    /// Taps are accepted from `-windowMs` (an early first note) to the last note + this.
    static let tailMs = 1500
    /// Two taps on the same pad closer than this are impossible for a finger (and debounced by the stage).
    static let minSamePadGapMs = 40
    /// At most 2 x notes + this many taps.
    static let spareTaps = 4
    /// `offsets` value of a note that no tap matched.
    static let missed = 9999

    // MARK: Rhythm templates (eighth-note ticks from the downbeat; shared by both seats in a round)

    static let templates: [[[Int]]] = [
        // Round 1: five quarter notes with at most two quarter rests.
        [[0, 2, 4, 6, 8], [0, 2, 4, 8, 10], [0, 2, 6, 8, 10], [0, 4, 6, 8, 10], [0, 2, 4, 6, 10], [0, 2, 6, 8, 12]],
        // Round 2: eight notes, eighths + quarters + rests over two bars.
        [[0, 2, 4, 5, 6, 8, 10, 12], [0, 1, 2, 4, 6, 8, 10, 11], [0, 2, 3, 4, 6, 8, 9, 10],
         [0, 2, 4, 6, 7, 8, 10, 12], [0, 2, 3, 4, 8, 9, 10, 12], [0, 1, 2, 4, 8, 10, 11, 12]],
        // Round 3: eleven notes with syncopation (offbeat notes held over the beat), two bars.
        [[0, 1, 3, 4, 6, 7, 8, 9, 11, 12, 14], [0, 2, 3, 5, 6, 8, 9, 10, 11, 13, 14],
         [0, 1, 3, 5, 6, 7, 8, 10, 11, 13, 14], [0, 3, 4, 6, 7, 8, 10, 11, 12, 14, 15],
         [0, 1, 2, 4, 5, 7, 8, 10, 11, 13, 14], [0, 2, 3, 4, 6, 7, 9, 10, 12, 13, 15]],
    ]

    /// One seat's pattern for one round.
    struct Pattern: Equatable {
        var round: Int
        var bpm: Int
        /// Eighth-note positions (the round's template, the same for both seats).
        var ticks: [Int]
        /// This seat's pad for every note (0...5, pentatonic low -> high).
        var pads: [Int]
        /// Pads in play (sorted). Taps on other pads are impossible (the stage dims them).
        var active: [Int]
        /// ms of every note from the downbeat (integer math, the same on every phone).
        var times: [Int]
        var count: Int { ticks.count }
        var lastMs: Int { times.last ?? 0 }
        /// Most taps a round may have.
        var maxTaps: Int { count * 2 + spareTaps }
    }

    // MARK: State / Move

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Moves made so far (0...6). Round = step / 2, seat = step % 2.
        var step: Int
        /// Points of every note (0...100), [seat][round][note]; -1 = not played yet.
        var points: [[[Int]]]
        /// Signed timing of every note in ms (tap − beat, negative = early), [seat][round][note]; `missed` = no match.
        var offsets: [[[Int]]]
        /// Unmatched taps (wrong pad or extra), [seat][round].
        var extras: [[Int]]
        /// Round score 0...100, [seat][round]; -1 = not played yet.
        var scores: [[Int]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this round is for (0...5) — a stale or replayed move can't land in another round.
        var r: Int
        /// Every tap of the round, flat: [pad, ms, pad, ms, ...]. ms since the count-in ended (the downbeat of note 1),
        /// non-decreasing, within -250 ... last note + 1500; pads in play; >= 40 ms between taps on the same pad;
        /// at most 2 x notes + 4 taps.
        var t: [Int]
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        let points = (0..<seats).map { _ in noteCounts.map { Array(repeating: -1, count: $0) } }
        let offsets = (0..<seats).map { _ in noteCounts.map { Array(repeating: missed, count: $0) } }
        return State(seed: setup.seed, step: 0, points: points, offsets: offsets,
                     extras: Array(repeating: Array(repeating: 0, count: rounds), count: seats),
                     scores: Array(repeating: Array(repeating: -1, count: rounds), count: seats), result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard wellFormed(state) else { return .illegal("bad state") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        let p = pattern(seed: state.seed, seat: seat, round: roundFor(step: state.step))
        if let why = check(move.t, pattern: p) { return .illegal(why) }
        return .ok
    }

    /// Why a round's taps are impossible for a real player (nil = fine). Comparisons only (never traps on Int.min/max).
    static func check(_ t: [Int], pattern p: Pattern) -> String? {
        guard t.count % 2 == 0 else { return "bad tap list" }
        guard t.count <= p.maxTaps * 2 else { return "too many taps" }
        var lastOnPad = Array(repeating: Int?.none, count: padCount)
        var last = -windowMs
        var k = 0
        while k + 1 < t.count {
            let pad = t[k], ms = t[k + 1]
            guard pad >= 0, pad < padCount, p.active.contains(pad) else { return "bad pad" }
            guard ms >= -windowMs, ms <= p.lastMs + tailMs else { return "tap time out of range" }
            guard ms >= last else { return "taps out of order" }
            if let prev = lastOnPad[pad], ms < prev + minSamePadGapMs { return "same pad tapped faster than a finger" }
            lastOnPad[pad] = ms
            last = ms
            k += 2
        }
        return nil
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard validate(move, by: seat, in: state) == .ok else { return s }
        let round = roundFor(step: s.step)
        let a = align(move.t, pattern: pattern(seed: s.seed, seat: seat, round: round))
        s.points[seat][round] = a.points
        s.offsets[seat][round] = a.offsets
        s.extras[seat][round] = a.extras
        s.scores[seat][round] = a.score
        s.step += 1
        if s.step >= steps {
            let t0 = total(s, seat: 0), t1 = total(s, seat: 1)
            s.result = t0 == t1 ? .draw : .win(t0 > t1 ? 0 : 1)
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(seatFor(step: state.step))
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<seats).map { seat -> Scoreboard.Line in
            let played = (0..<rounds).filter { roundScore(state, seat: seat, round: $0) != nil }
            guard let last = played.last, let rs = roundScore(state, seat: seat, round: last) else {
                return .init(score: "0", detail: "highest wins")
            }
            return .init(score: "\(total(state, seat: seat))", detail: "R\(last + 1) \(rs)")
        }
        let round = roundFor(step: state.step)
        let status = state.result != nil ? "Game over" : "Round \(round + 1) of \(rounds) · \(bpm[round]) BPM"
        return Scoreboard(lines: lines, status: status)
    }

    /// Plausible human play (round scores mostly 70-98): every note on the right pad with timing noise (a per-round
    /// skill), sometimes a slip (a missed note or a neighbouring pad) and now and then an extra tap. Always valid.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let round = roundFor(step: step)
        let p = pattern(seed: state.seed, seat: seatFor(step: step), round: round)
        let skill = rng.unit()
        let spread = 30 + skill * 70 + Double(round) * 12        // ms, uniform ±spread
        let bias = rng.double(-12, 18)                           // most people rush or drag a little
        var taps: [(pad: Int, ms: Int)] = []
        for i in 0..<p.count {
            let ms = p.times[i] + Int(bias + rng.jitter(spread))
            if rng.chance(0.035 + Double(round) * 0.015) {
                if rng.chance(0.5) { continue }                  // forgot this one
                let k = p.active.firstIndex(of: p.pads[i]) ?? 0  // a neighbouring pad instead
                let n = p.active[(k + (rng.chance(0.5) ? 1 : p.active.count - 1)) % p.active.count]
                taps.append((n, ms))
                continue
            }
            taps.append((p.pads[i], ms))
            if rng.chance(0.03) { taps.append((rng.pick(p.active), ms + rng.int(in: 90...170))) }
        }
        taps = taps.map { ($0.pad, min(max($0.ms, -windowMs), p.lastMs + tailMs)) }
        taps.sort { $0.ms < $1.ms }
        var out: [Int] = []
        var lastOnPad = Array(repeating: Int?.none, count: padCount)
        for tap in taps where out.count < p.maxTaps * 2 {
            if let prev = lastOnPad[tap.pad], tap.ms < prev + minSamePadGapMs { continue }
            lastOnPad[tap.pad] = tap.ms
            out += [tap.pad, tap.ms]
        }
        return Move(r: step, t: out)
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.points)|\(state.offsets)|\(state.extras)|\(state.scores)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }

    static func wellFormed(_ s: State) -> Bool {
        func ok(_ g: [[[Int]]]) -> Bool {
            g.count == seats && g.allSatisfy { seat in seat.count == rounds && seat.indices.allSatisfy { seat[$0].count == noteCounts[$0] } }
        }
        func ok2(_ g: [[Int]]) -> Bool { g.count == seats && g.allSatisfy { $0.count == rounds } }
        return ok(s.points) && ok(s.offsets) && ok2(s.extras) && ok2(s.scores)
    }

    /// A round's score (0...100); nil = not played.
    static func roundScore(_ s: State, seat: Seat, round: Int) -> Int? {
        guard s.scores.indices.contains(seat), s.scores[seat].indices.contains(round), s.scores[seat][round] >= 0 else { return nil }
        return s.scores[seat][round]
    }

    /// Sum of the rounds played.
    static func total(_ s: State, seat: Seat) -> Int {
        (0..<rounds).reduce(0) { $0 + (roundScore(s, seat: seat, round: $1) ?? 0) }
    }

    /// Points of one matched note from its |Δt| (100 up to 35 ms, linearly down to 0 at 220 ms, rounded).
    static func notePoints(_ delta: Int) -> Int {
        guard delta > -windowMs, delta < windowMs else { return 0 }
        let d = delta < 0 ? -delta : delta
        if d <= perfectMs { return 100 }
        if d >= zeroMs { return 0 }
        let span = zeroMs - perfectMs
        return (200 * (zeroMs - d) + span) / (2 * span)
    }

    /// What a note's timing reads as (the stage's pops and the summary use the same words).
    enum Judgement: Equatable {
        case perfect, great, early, late, miss
        var word: String {
            switch self {
            case .perfect: return "Perfect"
            case .great: return "Great"
            case .early: return "Early"
            case .late: return "Late"
            case .miss: return "Miss"
            }
        }
    }

    /// Perfect <= 35 ms, Great <= 90 ms, then Early / Late (still points up to 220 ms); `missed` = Miss.
    static func judgement(offset: Int) -> Judgement {
        guard offset > -windowMs - 1, offset < windowMs + 1 else { return .miss }
        let d = offset < 0 ? -offset : offset
        if d <= perfectMs { return .perfect }
        if d <= 90 { return .great }
        return offset < 0 ? .early : .late
    }

    struct Alignment: Equatable {
        var points: [Int]
        var offsets: [Int]
        /// Tap index matched to every note (-1 = none).
        var tapOfNote: [Int]
        var extras: Int
        var score: Int
    }

    /// The best order-preserving alignment of (validated) taps to the pattern's notes (see the type comment).
    /// dp[i][j] = best value using the first i notes and the first j taps, value = Σ points + 5 · notes · matched
    /// (the round score is mean − 5 · unmatched, so this ranks alignments exactly like the final score does).
    static func align(_ t: [Int], pattern p: Pattern) -> Alignment {
        let n = p.count, m = t.count / 2
        let bonus = extraPenalty * max(n, 1)
        func value(_ i: Int, _ j: Int) -> Int? {
            guard t[j * 2] == p.pads[i] else { return nil }
            let d = t[j * 2 + 1] - p.times[i]
            guard d >= -windowMs, d <= windowMs else { return nil }
            return notePoints(d) + bonus
        }
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in 1...n {
                for j in 1...m {
                    var best = max(dp[i - 1][j], dp[i][j - 1])
                    if let v = value(i - 1, j - 1) { best = max(best, dp[i - 1][j - 1] + v) }
                    dp[i][j] = best
                }
            }
        }
        var tapOfNote = Array(repeating: -1, count: n)
        var i = n, j = m
        while i > 0, j > 0 {
            if let v = value(i - 1, j - 1), dp[i][j] == dp[i - 1][j - 1] + v {
                tapOfNote[i - 1] = j - 1
                i -= 1
                j -= 1
            } else if dp[i][j] == dp[i - 1][j] {
                i -= 1
            } else {
                j -= 1
            }
        }
        var points = Array(repeating: 0, count: n)
        var offsets = Array(repeating: missed, count: n)
        var matched = 0
        for k in 0..<n where tapOfNote[k] >= 0 {
            let d = t[tapOfNote[k] * 2 + 1] - p.times[k]
            points[k] = notePoints(d)
            offsets[k] = d
            matched += 1
        }
        let extras = m - matched
        let sum = points.reduce(0, +)
        let mean = n > 0 ? (2 * sum + n) / (2 * n) : 0
        return Alignment(points: points, offsets: offsets, tapOfNote: tapOfNote, extras: extras,
                         score: max(0, mean - extraPenalty * extras))
    }

    // MARK: Patterns (deterministic, from the seed)

    /// ms of an eighth-note tick at a tempo (integer math).
    static func tickMs(_ tick: Int, bpm: Int) -> Int { tick * 30_000 / max(bpm, 1) }

    /// ms of a beat at a tempo (integer math; beats may be negative for the lead-in / count-in).
    static func beatMs(_ beat: Int, bpm: Int) -> Int { beat * 60_000 / max(bpm, 1) }

    /// The round's rhythm template index (shared by both seats).
    static func templateIndex(seed: MatchSeed, round: Int) -> Int {
        let r = min(max(round, 0), rounds - 1)
        var g = SeededRandom(seed: seed, stream: 0xBEA7_00 &+ UInt64(r))
        return g.int(templates[r].count)
    }

    /// A seat's pattern in a round: the round's shared rhythm + this seat's own pads (never the other seat's sequence).
    static func pattern(seed: MatchSeed, seat: Seat, round: Int) -> Pattern {
        let r = min(max(round, 0), rounds - 1), st = seat == 1 ? 1 : 0
        let ticks = templates[r][templateIndex(seed: seed, round: r)]
        func build(_ seat: Int, avoid: [Int]?) -> (pads: [Int], active: [Int]) {
            var g = SeededRandom(seed: seed, stream: 0xBEA8_00 &+ UInt64(r * 2 + seat))
            var all = Array(0..<padCount)
            g.shuffle(&all)
            let active = Array(all.prefix(padsInPlay[r])).sorted()
            var pads = padSequence(ticks: ticks, active: active, round: r, &g)
            var tries = 0
            while let avoid, pads == avoid, tries < 24 { pads = padSequence(ticks: ticks, active: active, round: r, &g); tries += 1 }
            return (pads, active)
        }
        let first = build(0, avoid: nil)
        let mine = st == 0 ? first : build(1, avoid: first.pads)
        return Pattern(round: r, bpm: bpm[r], ticks: ticks, pads: mine.pads, active: mine.active,
                       times: ticks.map { tickMs($0, bpm: bpm[r]) })
    }

    /// A melodic walk over the pads in play (pads are in pitch order, neighbours on the ring): mostly steps of 1-2,
    /// sometimes a leap; no pad twice in a row except round 3's deliberate repeats (2-3 quick same-pad pairs).
    /// Uses at least 3 pads (round 1) / 5 pads (rounds 2-3). Re-rolls (bounded) until the walk qualifies.
    static func padSequence(ticks: [Int], active: [Int], round: Int, _ g: inout SeededRandom) -> [Int] {
        let n = active.count, count = ticks.count
        guard n > 1, count > 0 else { return Array(repeating: active.first ?? 0, count: count) }
        let minDistinct = round == 0 ? 3 : 5
        let maxLeap = round == 0 ? 2 : (round == 1 ? 3 : 4)
        var best: [Int] = []
        for _ in 0..<16 {
            var repeats = Set<Int>()
            if round == 2 {
                var quick = (1..<count).filter { ticks[$0] - ticks[$0 - 1] == 1 }
                g.shuffle(&quick)
                let want = 2 + g.int(2)
                for c in quick where repeats.count < want && !repeats.contains(c - 1) && !repeats.contains(c + 1) {
                    repeats.insert(c)
                }
            }
            var idx = g.int(n)
            var out = [active[idx]]
            for i in 1..<count {
                if repeats.contains(i) { out.append(out[i - 1]); continue }
                let step = g.chance(0.7) ? 1 + g.int(2) : 1 + g.int(maxLeap)
                var j = g.chance(0.5) ? idx + step : idx - step
                if j < 0 || j >= n { j = 2 * idx - j }           // bounce off the ends of the scale
                j = min(max(j, 0), n - 1)
                if j == idx { j = idx == 0 ? 1 : idx - 1 }
                idx = j
                out.append(active[idx])
            }
            best = out
            if Set(out).count >= min(minDistinct, n) { break }
        }
        return best
    }
}
