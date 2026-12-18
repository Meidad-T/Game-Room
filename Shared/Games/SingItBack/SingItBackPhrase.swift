import Foundation

// Sing It Back — the phrase model (what the robot choir sings and what you sing back).
//
// A phrase is a short run of sung syllables ("boop beep laaa"). Pitch is in semitones above the phrase's lowest
// note; time is in ticks (a tick = a sixteenth note, 4 per beat). Everything here is plain Ints from `SeededRandom`,
// so both phones build the exact same phrase from the match seed.

/// The vowel classes the game judges as "words". Ordered along the vowel chain (front to back), so the neighbours
/// (ee-eh, eh-ah, ah-oh, oh-oo) are the acoustically close pairs that get partial credit.
enum SingItBackVowel: Int, CaseIterable, Codable {
    case ee = 0, eh, ah, oh, oo

    var label: String { ["ee", "eh", "ah", "oh", "oo"][rawValue] }

    /// 0 = same vowel, 1 = neighbour on the chain, 2+ = far apart.
    func distance(to other: SingItBackVowel) -> Int { rawValue > other.rawValue ? rawValue - other.rawValue : other.rawValue - rawValue }
}

/// Consonants only shape the synth (and the read-out); they are not judged (see `SingItBackScore`).
enum SingItBackConsonant: Int, Codable {
    case none = 0, b, d, g, k, p, m, n, l, r, h
}

struct SingItBackSyllable: Equatable {
    let text: String
    let onset: SingItBackConsonant
    let vowel: SingItBackVowel
    let coda: SingItBackConsonant

    init(_ text: String, _ onset: SingItBackConsonant, _ vowel: SingItBackVowel, _ coda: SingItBackConsonant = .none) {
        self.text = text; self.onset = onset; self.vowel = vowel; self.coda = coda
    }

    /// The fun set. Index = `SingItBackNote.syllable` (append only: indices are inside sent moves' phrases).
    static let all: [SingItBackSyllable] = [
        .init("beep", .b, .ee, .p), .init("dee", .d, .ee), .init("mee", .m, .ee),
        .init("hey", .h, .eh), .init("meh", .m, .eh),
        .init("la", .l, .ah), .init("ka", .k, .ah), .init("ra", .r, .ah), .init("ma", .m, .ah), .init("na", .n, .ah),
        .init("bo", .b, .oh), .init("ro", .r, .oh), .init("no", .n, .oh),
        .init("boop", .b, .oo, .p), .init("doo", .d, .oo), .init("boo", .b, .oo), .init("goo", .g, .oo),
    ]

    static func at(_ index: Int) -> SingItBackSyllable { all[index >= 0 && index < all.count ? index : 0] }

    /// The letter that stretches on long notes ("beeeep", "laaaa", "boooop", "heyyy", "mehhh", "nohhh").
    var stretch: Character {
        switch vowel {
        case .ee, .oo, .ah: return text.last(where: { "aeiou".contains($0) }) ?? "a"
        case .eh: return text.last ?? "h"
        case .oh: return "h"
        }
    }

    /// What to write on screen for a note `ticks` long: long notes stretch the vowel.
    func display(ticks: Int) -> String {
        let extra = ticks >= 12 ? 3 : (ticks >= 8 ? 2 : (ticks >= 6 ? 1 : 0))
        guard extra > 0 else { return text }
        var chars = Array(text)
        let ch = stretch
        if vowel == .oh {
            chars.append(contentsOf: Array(repeating: ch, count: extra + 1))       // "bo" -> "bohhh"
        } else if let at = chars.lastIndex(of: ch) {
            chars.insert(contentsOf: Array(repeating: ch, count: extra), at: at)    // "la" -> "laaa", "beep" -> "beeeep"
        }
        return String(chars)
    }
}

struct SingItBackNote: Codable, Equatable {
    /// Index into `SingItBackSyllable.all`.
    var syllable: Int
    /// Semitones above the phrase's lowest note.
    var semi: Int
    /// Start in ticks (sixteenths) from the phrase start.
    var start: Int
    /// Length in ticks.
    var length: Int
    /// The voice slides into this pitch from the previous note (a funny "wheee").
    var slide: Bool

    var syl: SingItBackSyllable { SingItBackSyllable.at(syllable) }
    var vowel: SingItBackVowel { syl.vowel }
}

struct SingItBackPhrase: Codable, Equatable {
    var round: Int
    var bpm: Int
    /// MIDI note of `semi == 0` for the demo voice (scoring is transposition-invariant, so this is only the demo key).
    var root: Int
    var notes: [SingItBackNote]

    static let ticksPerBeat = 4

    /// Integer ms of a tick position (exact, used by the scoring).
    func ms(ticks: Int) -> Int { ticks * 15000 / max(1, bpm) }
    func onsetMs(_ i: Int) -> Int { ms(ticks: notes[i].start) }
    func lengthMs(_ i: Int) -> Int { ms(ticks: notes[i].start + notes[i].length) - onsetMs(i) }
    /// Phrase length (ms) from the first onset to the end of the last note.
    var durationMs: Int { notes.last.map { ms(ticks: $0.start + $0.length) } ?? 0 }
    /// Target pitch of note i in tenths of a MIDI semitone (demo key).
    func pitchTenths(_ i: Int) -> Int { (root + notes[i].semi) * 10 }
    var range: Int { (notes.map(\.semi).max() ?? 0) - (notes.map(\.semi).min() ?? 0) }
    /// Words to show on screen, one per note.
    var words: [String] { notes.map { $0.syl.display(ticks: $0.length) } }
}

/// Builds the phrases. Per round a TEMPLATE (rhythm, tempo, contour shape) is shared by both seats, so the round is
/// equally hard for both; each seat gets its own syllables and exact intervals, so watching the friend's replay
/// doesn't give yours away.
enum SingItBackPhrases {
    static let rounds = 3

    struct Spec {
        let count: Int
        let bpm: ClosedRange<Int>
        let range: ClosedRange<Int>   // semitones, lowest to highest note
        let syllables: Int            // distinct syllables (distinct vowels) per phrase
    }

    /// R1 ~4 notes in a small range; R2 ~6 notes over about an octave; R3 8 notes up to 1.5 octaves + a long held note.
    static let specs: [Spec] = [
        Spec(count: 4, bpm: 92...104, range: 5...7, syllables: 2),
        Spec(count: 6, bpm: 100...112, range: 10...12, syllables: 3),
        Spec(count: 8, bpm: 108...120, range: 14...18, syllables: 4),
    ]

    struct Template: Equatable {
        var bpm: Int
        var starts: [Int]
        var lengths: [Int]
        /// Contour shape: a level 0...1000 per note (shared), realised per seat in semitones.
        var levels: [Int]
        var slides: [Bool]
        /// Per note: repeat the previous note's pitch ("la la la").
        var repeats: [Bool]
    }

    static func template(seed: MatchSeed, round: Int) -> Template {
        let r = max(0, min(rounds - 1, round))
        let spec = specs[r]
        var rng = SeededRandom(seed: seed, stream: 0x51_4700 + UInt64(r))
        let bpm = rng.int(in: spec.bpm)
        let n = spec.count

        // Rhythm: eighths and quarters; later rounds add dotted values (syncopation), one rest, and a long note.
        var lengths: [Int] = []
        let choices: [[Int]] = [[2, 2, 4], [2, 2, 3, 4, 6], [2, 2, 3, 4, 6]]
        for _ in 0..<n { lengths.append(rng.pick(choices[r])) }
        // Dotted values come in pairs (3+1 would be too fast), so a 3 is followed by a note that re-aligns the beat.
        for i in 0..<n where lengths[i] == 3 { if i + 1 < n { lengths[i + 1] = lengths[i + 1] == 3 ? 3 : 5 } else { lengths[i] = 4 } }
        lengths[n - 1] = max(lengths[n - 1], 4)
        if r == 2 {
            // The long held note ("laaaaaa"): the last note, or the one before a final short tag.
            let held = rng.chance(0.6) ? n - 1 : n - 2
            lengths[held] = rng.pick([8, 10, 12])
        }
        var starts: [Int] = []
        var t = 0
        let restAt = r == 0 ? -1 : 1 + rng.int(n - 2)
        for i in 0..<n {
            if i == restAt { t += 2 }
            starts.append(t)
            t += lengths[i]
        }

        // Contour: funny shapes with big jumps.
        var levels = [Int](repeating: 0, count: n)
        let shape = rng.int(6)
        for i in 0..<n {
            let x = n > 1 ? i * 1000 / (n - 1) : 0
            switch shape {
            case 0: levels[i] = i % 2 == 0 ? 120 + x / 6 : 750 + x / 5 - 50          // zigzag, getting wider
            case 1: levels[i] = i == n - 1 ? 0 : x * 9 / 10 + 100                       // rocket up, then a drop
            case 2: levels[i] = i == n - 1 ? 1000 : 900 - x * 8 / 10                     // dive down, then a squeak
            case 3: levels[i] = 1000 - (2 * x - 1000) * (2 * x - 1000) / 1000           // arch
            case 4: levels[i] = i % 2 == 0 ? 0 : 1000 - (i % 4 == 1 ? 0 : 300)           // yodel: octave jumps
            default: levels[i] = (2 * x - 1000) * (2 * x - 1000) / 1000                // valley: high, low, high
            }
            levels[i] = max(0, min(1000, levels[i] + rng.int(in: -120...120)))
        }
        // Slides on the biggest jump(s) of R2/R3.
        var slides = [Bool](repeating: false, count: n)
        if r > 0 {
            var jumps = (1..<n).map { (i: $0, size: abs(levels[$0] - levels[$0 - 1])) }
            jumps.sort { $0.size != $1.size ? $0.size > $1.size : $0.i < $1.i }
            for j in jumps.prefix(r) where lengths[j.i] >= 3 { slides[j.i] = true }
        }
        // One repeated pitch in R2/R3 ("la la") where there is no slide.
        var repeats = [Bool](repeating: false, count: n)
        if r > 0 {
            let i = 1 + rng.int(n - 1)
            if !slides[i] { repeats[i] = true }
        }
        return Template(bpm: bpm, starts: starts, lengths: lengths, levels: levels, slides: slides, repeats: repeats)
    }

    /// The phrase `seat` sings in `round` (0-based).
    static func phrase(seed: MatchSeed, round: Int, seat: Int) -> SingItBackPhrase {
        let r = max(0, min(rounds - 1, round))
        let spec = specs[r]
        let tpl = template(seed: seed, round: r)
        var rng = SeededRandom(seed: seed, stream: 0x51_4800 + UInt64(r * 2 + (seat == 1 ? 1 : 0)))
        let n = spec.count
        let range = rng.int(in: spec.range)

        var semis = [Int](repeating: 0, count: n)
        for i in 0..<n {
            if tpl.repeats[i], i > 0 { semis[i] = semis[i - 1]; continue }
            let base = tpl.levels[i] * range
            semis[i] = max(0, min(range, (base + 500) / 1000 + rng.int(in: -2...2)))
            // No accidental repeats: nudge away from the previous pitch.
            if i > 0, semis[i] == semis[i - 1] { semis[i] = semis[i] >= range ? semis[i] - 2 : semis[i] + 2 }
        }
        // Stretch to use the whole range (lowest note = 0, highest = range).
        let lo = semis.min() ?? 0, hi = semis.max() ?? 0
        if hi > lo { semis = semis.map { ($0 - lo) * range / (hi - lo) } } else { semis = semis.map { _ in 0 } }

        // Syllables: k distinct vowels, arranged in a pattern (AABA, ABCA...).
        var byVowel = SingItBackVowel.allCases.map { v in SingItBackSyllable.all.indices.filter { SingItBackSyllable.all[$0].vowel == v } }
        rng.shuffle(&byVowel)
        let chosen = byVowel.prefix(spec.syllables).map { rng.pick($0) }
        // Every chosen syllable once, the rest random (often repeating: "la la la"), then shuffled.
        var pattern = Array(0..<chosen.count)
        while pattern.count < n { pattern.append(rng.chance(0.35) ? pattern[pattern.count - 1] : rng.int(chosen.count)) }
        rng.shuffle(&pattern)

        let root = 60 - range / 2 + rng.int(in: -2...2)
        let notes = (0..<n).map { i in
            SingItBackNote(syllable: chosen[pattern[i]], semi: semis[i], start: tpl.starts[i], length: tpl.lengths[i],
                           slide: tpl.slides[i])
        }
        return SingItBackPhrase(round: r, bpm: tpl.bpm, root: root, notes: notes)
    }
}
