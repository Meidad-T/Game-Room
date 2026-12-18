import Foundation

/// Sing It Back — hear a silly voice sing ONE syllable over and over ("la la laaaa la") ending in a very long glide,
/// sing it back. Three rounds (a new syllable each), highest total wins.
///
/// Turn order (one Move per turn, strict alternation): R1 seat 0, R1 seat 1, R2 seat 0, R2 seat 1, R3 seat 0, R3 seat 1.
/// Both seats sing the same syllable, rhythm, contour shape and glide shape per round, each with their own exact
/// melody (`SingItBackPhrases`). A round scores 0...100 (`SingItBackScore`: pitch 55 % (the glide counts as 3 notes),
/// rhythm 30 %, sound 15 %).
///
/// The Move is the raw input: what the sender's analyzer HEARD in the recording (`SingItBackFeatures`, quantized
/// Ints: sung notes + a 50 ms pitch contour), never the score. `apply` recomputes the score with the engine's
/// deterministic integer scoring, so the friend's phone gets exactly the same number. The audio itself never travels
/// in the message (it goes to the chat as a separate attachment, display only).
enum SingItBackRules: GameRules {
    static let rounds = SingItBackPhrases.rounds
    static let seats = 2
    static var steps: Int { rounds * seats }

    /// The recording covers `leadMs` before note 1 is due until `tailMs` after the phrase ends (the stage trims the
    /// audio to exactly this window before analysing it, so every real feature lies inside it).
    static let leadMs = 800
    static let tailMs = 1000
    /// A small slack for frame rounding at the window edges (ms).
    static let edgeSlackMs = 60

    /// How a take ended.
    enum Take: Int {
        /// Sung (the features are what the analyzer heard).
        case sung = 0
        /// No microphone access: the player skipped the round (0 points).
        case noMic = 1
        /// The round started (recording) and was closed before it was sent: it counts as 0 (anti-redo).
        case interrupted = 2
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Moves made so far (0...6). Round = step / 2, seat = step % 2.
        var step: Int
        /// Round score 0...100, [seat][round]; -1 = not played yet.
        var score: [[Int]]
        /// [pitch, rhythm, words] 0...100 per [seat][round] (zeros when not played).
        var parts: [[[Int]]]
        /// `Take` raw value per [seat][round].
        var take: [[Int]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this take is for (0...5): a stale or replayed move can't land in another round.
        var r: Int
        /// `Take` raw value (0 sung, 1 no mic, 2 interrupted). Not sung = no notes, no contour.
        var x: Int
        /// Contour start, ms relative to the phrase start (multiple of 10).
        var s: Int
        /// Contour base pitch, tenths of a MIDI semitone.
        var b: Int
        /// Sung notes, 5 Ints each: onset ms, duration ms, pitch tenths (0 = none), vowel (-1...4), confidence 0...9.
        var n: [Int]
        /// Contour levels every 50 ms (0 silent, 1...63).
        var k: [Int]
    }

    // MARK: Move <-> features

    static func move(step: Int, features f: SingItBackFeatures, take: Take = .sung) -> Move {
        guard take == .sung else { return Move(r: step, x: take.rawValue, s: 0, b: 600, n: [], k: []) }
        return Move(r: step, x: 0, s: f.contourStart, b: f.contourBase,
                    n: f.notes.flatMap { [$0.on, $0.dur, $0.p, $0.v, $0.c] }, k: f.contour)
    }

    /// The features a move carries (nil if its note list is malformed). Not range-checked: see `validate`.
    static func features(of m: Move) -> SingItBackFeatures? {
        guard m.n.count % 5 == 0, m.n.count <= SingItBackFeatures.maxNotes * 5,
              m.k.count <= SingItBackFeatures.maxContour else { return nil }
        let notes = stride(from: 0, to: m.n.count, by: 5).map {
            SingItBackSungNote(on: m.n[$0], dur: m.n[$0 + 1], p: m.n[$0 + 2], v: m.n[$0 + 3], c: m.n[$0 + 4])
        }
        return SingItBackFeatures(notes: notes, contourStart: m.s, contourBase: m.b, contour: m.k)
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seed: setup.seed, step: 0,
              score: Array(repeating: Array(repeating: -1, count: rounds), count: seats),
              parts: Array(repeating: Array(repeating: [0, 0, 0], count: rounds), count: seats),
              take: Array(repeating: Array(repeating: 0, count: rounds), count: seats), result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard state.score.count == seats, state.score.allSatisfy({ $0.count == rounds }),
              state.parts.count == seats, state.parts.allSatisfy({ $0.count == rounds && $0.allSatisfy { $0.count == 3 } }),
              state.take.count == seats, state.take.allSatisfy({ $0.count == rounds }) else { return .illegal("bad state") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        guard (0...2).contains(move.x) else { return .illegal("bad take") }
        guard let f = features(of: move) else { return .illegal("bad note list") }
        guard f.isWellFormed else { return .illegal("features out of range") }
        if move.x != Take.sung.rawValue {
            guard move.n.isEmpty, move.k.isEmpty else { return .illegal("a skipped take has no singing") }
            return .ok
        }
        // Plausibility: everything heard lies inside the recording window of this phrase.
        let p = phrase(state, step: state.step)
        let lo = -leadMs - edgeSlackMs, hi = p.durationMs + tailMs + edgeSlackMs
        // The analyzer quantizes times to 10 ms.
        guard f.contourStart % 10 == 0, f.notes.allSatisfy({ $0.on % 10 == 0 && $0.dur % 10 == 0 }) else {
            return .illegal("times not quantized")
        }
        for n in f.notes {
            guard n.on >= lo, n.on + n.dur <= hi else { return .illegal("note outside the recording") }
        }
        if !f.contour.isEmpty {
            guard f.contourStart >= lo,
                  f.contourStart + f.contour.count * SingItBackFeatures.contourStepMs <= hi + SingItBackFeatures.contourStepMs
            else { return .illegal("contour outside the recording") }
        }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard validate(move, by: seat, in: state) == .ok else { return s }
        let round = roundFor(step: s.step)
        let result = score(move, in: state)
        s.score[seat][round] = result.total
        s.parts[seat][round] = [result.pitch, result.rhythm, result.words]
        s.take[seat][round] = move.x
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
            let played = (0..<rounds).filter { points(state, seat: seat, round: $0) != nil }
            guard let last = played.last else { return .init(score: "0", detail: "highest wins") }
            return .init(score: "\(total(state, seat: seat))", detail: "R\(last + 1) \(points(state, seat: seat, round: last) ?? 0)")
        }
        let status: String
        if state.result != nil {
            status = "Game over"
        } else {
            let round = roundFor(step: state.step)
            let p = phrase(state, step: state.step)
            status = "Round \(round + 1) of \(rounds) · \(p.syllable.text) ×\(p.melodyCount) + glide"
        }
        return Scoreboard(lines: lines, status: status)
    }

    /// A synthetic singer: the phrase with human-like pitch / timing slips, vowel mix-ups and the odd missed note.
    /// Mostly 55-95 points.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let p = phrase(state, step: step)
        let skill = rng.double(0.35, 0.75)   // imitation skill 0.35 -> ~67 avg, 0.75 -> ~88
        var f = SingItBackFeatures.imitation(of: p, skill: skill, rng: &rng)
        let lo = -leadMs, hi = p.durationMs + tailMs
        f.notes = f.notes.filter { $0.on >= lo && $0.on + $0.dur <= hi }
        if f.contourStart < lo { f.contour = []; f.contourStart = 0 }
        while !f.contour.isEmpty, f.contourStart + f.contour.count * SingItBackFeatures.contourStepMs > hi { f.contour.removeLast() }
        return move(step: step, features: f)
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.score)|\(state.parts)|\(state.take)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }
    static func step(round: Int, seat: Seat) -> Int { round * seats + seat }

    /// The phrase the seat of `step` sings.
    static func phrase(_ state: State, step: Int) -> SingItBackPhrase {
        SingItBackPhrases.phrase(seed: state.seed, round: roundFor(step: step), seat: seatFor(step: step))
    }

    static func phrase(seed: MatchSeed, round: Int, seat: Seat) -> SingItBackPhrase {
        SingItBackPhrases.phrase(seed: seed, round: round, seat: seat)
    }

    /// The engine's score of a (valid) move for the state's current step. Skipped takes score 0.
    static func score(_ move: Move, in state: State) -> SingItBackScore.Result {
        let p = phrase(state, step: move.r)
        guard move.x == Take.sung.rawValue, let f = features(of: move) else {
            return SingItBackScore.score(.empty, phrase: p)
        }
        return SingItBackScore.score(f, phrase: p)
    }

    static func points(_ state: State, seat: Seat, round: Int) -> Int? {
        guard state.score.indices.contains(seat), state.score[seat].indices.contains(round),
              state.score[seat][round] >= 0 else { return nil }
        return state.score[seat][round]
    }

    static func parts(_ state: State, seat: Seat, round: Int) -> [Int] {
        guard state.parts.indices.contains(seat), state.parts[seat].indices.contains(round),
              state.parts[seat][round].count == 3 else { return [0, 0, 0] }
        return state.parts[seat][round]
    }

    static func take(_ state: State, seat: Seat, round: Int) -> Take {
        guard state.take.indices.contains(seat), state.take[seat].indices.contains(round) else { return .sung }
        return Take(rawValue: state.take[seat][round]) ?? .sung
    }

    /// Sum of the rounds played so far.
    static func total(_ state: State, seat: Seat) -> Int {
        (0..<rounds).reduce(0) { $0 + (points(state, seat: seat, round: $1) ?? 0) }
    }

    /// A funny one-liner for a round score (`glide` = the glide's points 0...100, -1 = unknown / none).
    static func verdict(_ score: Int, take: Take = .sung, glide: Int = -1) -> String {
        switch take {
        case .noMic: return "Skipped · no mic"
        case .interrupted: return "Round interrupted"
        case .sung: break
        }
        // The glide is the punchline: a great one or a missing one gets its own line in the middle scores.
        if glide >= 0, (45..<90).contains(score) {
            if glide < 25 { return "Where did the swoosh go?" }
            if glide >= 90 { return "Swoosh champion!" }
        }
        switch score {
        case 95...: return "Pop star!"
        case 90..<95: return "Robot approved"
        case 80..<90: return "Shower legend"
        case 70..<80: return "Karaoke hero"
        case 60..<70: return "Close-ish!"
        case 45..<60: return "Creative remix"
        case 30..<45: return "Interpretive dance"
        case 15..<30: return "Was that a goose?"
        case 1..<15: return "The robots are confused"
        default: return "Crickets..."
        }
    }
}
