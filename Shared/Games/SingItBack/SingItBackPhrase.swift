import Foundation

// Sing It Back — the phrase model (what the demo voice sings and what you sing back).
//
// A phrase is ONE silly syllable sung over and over ("la la laaaa la") with short and long notes and big jumps, and
// it always ends in a very long GLIDE (a slide up to a squeak or down to a growl; round 3 does both). Pitch is in
// semitones above the phrase's lowest point; time is in ticks (a tick = a sixteenth note, 4 per beat). Everything here
// is plain Ints from `SeededRandom`, so both phones build the exact same phrase from the match seed.

/// The vowel classes the game judges as the "sound". Ordered along the vowel chain (front to back), so the neighbours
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
    static func index(of text: String) -> Int { all.firstIndex { $0.text == text } ?? 0 }

    /// The letter that stretches on long notes ("beeeep", "laaaa", "boooop", "heyyy", "mehhh", "nooooo", "bohhh").
    var stretch: Character {
        switch vowel {
        case .ee, .oo, .ah: return text.last(where: { "aeiou".contains($0) }) ?? "a"
        case .eh: return text.last ?? "h"
        case .oh: return text == "no" ? "o" : "h"
        }
    }

    /// Extra letters for a note `ticks` long (long notes stretch: "la", "laaa", "laaaa", "laaaaa").
    static func extraLetters(ticks: Int) -> Int { ticks >= 12 ? 4 : (ticks >= 8 ? 3 : (ticks >= 6 ? 2 : 0)) }

    /// What to write on screen for a note `ticks` long (a glide stretches the most: "laaaaaa").
    func display(ticks: Int, glide: Bool = false) -> String { display(extra: glide ? 5 : Self.extraLetters(ticks: ticks)) }

    func display(extra: Int) -> String {
        guard extra > 0 else { return text }
        var chars = Array(text)
        let ch = stretch
        if vowel == .oh && ch == "h" {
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
    /// Semitones above the phrase's lowest point (a glide: where it starts).
    var semi: Int
    /// Start in ticks (sixteenths) from the phrase start.
    var start: Int
    /// Length in ticks.
    var length: Int
    /// The voice slides into this pitch from the previous note (a funny "wheee").
    var slide: Bool
    /// The GLIDE: semitones travelled per leg, one after the other, over the note ([9] = up 9 to a squeak, [-10] =
    /// down 10 to a growl, [8, -12] = up, then down). Empty = a plain note. See `SingItBackPhrases.glidePath`.
    var legs: [Int] = []

    var syl: SingItBackSyllable { SingItBackSyllable.at(syllable) }
    var vowel: SingItBackVowel { syl.vowel }
    var isGlide: Bool { !legs.isEmpty }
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
    /// Target pitch of note i (a glide: where it starts) in tenths of a MIDI semitone (demo key).
    func pitchTenths(_ i: Int) -> Int { (root + notes[i].semi) * 10 }
    /// Target pitch of note i at `permille` of its length (follows the glide's path).
    func pitchTenths(_ i: Int, permille: Int) -> Int {
        pitchTenths(i) + SingItBackPhrases.glideOffset(notes[i].legs, permille: permille)
    }
    /// Target pitch of note i at phrase time `ms`.
    func pitchTenths(_ i: Int, atMs ms: Int) -> Int {
        let len = max(1, lengthMs(i))
        return pitchTenths(i, permille: (ms - onsetMs(i)) * 1000 / len)
    }
    /// The pitch the analyzer reports for a perfect take of note i (the median over 40-90 % of it): for a glide, a
    /// point along its path (used to line notes up, never as the glide's score).
    func alignTenths(_ i: Int) -> Int {
        guard notes[i].isGlide else { return pitchTenths(i) }
        let v = stride(from: 400, through: 900, by: 50).map { pitchTenths(i, permille: $0) }.sorted()
        return v[(v.count - 1) / 2]
    }
    /// Lowest / highest target pitch (tenths), glides included.
    var lowestTenths: Int { notes.indices.map { i in SingItBackPhrases.glideExtent(notes[i].legs).lo * 10 + pitchTenths(i) }.min() ?? 600 }
    var highestTenths: Int { notes.indices.map { i in SingItBackPhrases.glideExtent(notes[i].legs).hi * 10 + pitchTenths(i) }.max() ?? 600 }
    /// Semitones from the lowest to the highest point (glides included).
    var range: Int { (highestTenths - lowestTenths) / 10 }
    /// The one syllable of the phrase.
    var syllable: SingItBackSyllable { notes.first?.syl ?? SingItBackSyllable.at(0) }
    /// The glide (the last note), if any.
    var glideIndex: Int? { notes.lastIndex { $0.isGlide } }
    /// Notes before the glide.
    var melodyCount: Int { notes.filter { !$0.isGlide }.count }
    /// Words to show on screen, one per note (long notes stretch: "laaaa"; the glide "laaaaaa").
    var words: [String] { notes.map { $0.syl.display(ticks: $0.length, glide: $0.isGlide) } }
}

/// Builds the phrases. Per round a TEMPLATE (the syllable, rhythm, tempo, contour shape, the glide's shape) is shared
/// by both seats, so the round is equally hard for both; each seat gets its own exact melody (intervals, where the
/// glide starts, its size +-1), so watching the friend's replay doesn't give yours away.
enum SingItBackPhrases {
    static let rounds = 3

    struct Spec {
        /// Sung notes before the glide.
        let count: Int
        let bpm: ClosedRange<Int>
        /// Semitones, lowest to highest melody note (the glide goes beyond).
        let range: ClosedRange<Int>
        /// Held notes ("laaaa") among the melody notes.
        let longNotes: Int
        /// Length of the glide (ms).
        let glideMs: ClosedRange<Int>
        /// 1 = one long slide, 2 = a double glide (up to a squeak and down to a growl, or the other way).
        let legs: Int
        /// Semitones of the (first) leg.
        let legSize: ClosedRange<Int>
        /// At most this many ticks before the glide (keeps the phrase inside the recording / message budget).
        let maxTicks: Int
    }

    /// R1 5 notes + a glide; R2 6 notes (a held one, a rest, a slide) + a bigger glide; R3 8 notes (two held, two
    /// slides) + a double glide.
    static let specs: [Spec] = [
        Spec(count: 5, bpm: 96...108, range: 5...7, longNotes: 1, glideMs: 1500...1800, legs: 1, legSize: 7...9, maxTicks: 22),
        Spec(count: 6, bpm: 100...112, range: 7...9, longNotes: 1, glideMs: 1800...2200, legs: 1, legSize: 9...11, maxTicks: 28),
        Spec(count: 8, bpm: 112...120, range: 8...10, longNotes: 2, glideMs: 2000...2400, legs: 2, legSize: 6...9, maxTicks: 34),
    ]

    /// The round syllables to pick from, by vowel (sung many times + held + glided, so they must be FUN to stretch).
    static let pool: [SingItBackVowel: [String]] = [
        .ee: ["mee", "dee", "beep"], .eh: ["hey", "meh"], .ah: ["la", "ma", "na"], .oh: ["no"],
        .oo: ["boo", "goo", "doo", "boop"],
    ]

    /// The syllable of each round (shared by both seats): a different vowel every round; round 1 opens with an easy
    /// open one (ah / ee / oo).
    static func syllables(seed: MatchSeed) -> [Int] {
        var rng = SeededRandom(seed: seed, stream: 0x51_4A00)
        var vowels = SingItBackVowel.allCases
        rng.shuffle(&vowels)
        if let k = vowels.firstIndex(where: { [.ah, .ee, .oo].contains($0) }) { vowels.swapAt(0, k) }
        return vowels.prefix(rounds).map { SingItBackSyllable.index(of: rng.pick(pool[$0] ?? ["la"])) }
    }

    // MARK: The glide's path (shared by the score, the synth, the demo singer and the staff)

    /// Knots (permille of the note, tenths above its start pitch), piecewise linear: the start is held for a moment,
    /// each leg slides (a short hold at a turn), the end arrives at 85 % and is held (where the demo voice wobbles).
    static func glidePath(_ legs: [Int]) -> [(at: Int, tenths: Int)] {
        guard !legs.isEmpty else { return [(0, 0), (1000, 0)] }
        let startHold = 120, endAt = 850, turnHold = 60
        let k = legs.count
        let slide = (endAt - startHold - turnHold * (k - 1)) / k
        var out: [(at: Int, tenths: Int)] = [(0, 0), (startHold, 0)]
        var t = startHold, v = 0
        for (i, leg) in legs.enumerated() {
            t = i == k - 1 ? endAt : t + slide
            v += max(-40, min(40, leg)) * 10
            out.append((t, v))
            if i < k - 1 { t += turnHold; out.append((t, v)) }
        }
        out.append((1000, v))
        return out
    }

    /// Tenths above the start pitch at `permille` of the note (integers only: the score uses it).
    static func glideOffset(_ legs: [Int], permille: Int) -> Int {
        guard !legs.isEmpty else { return 0 }
        let path = glidePath(legs)
        let x = max(0, min(1000, permille))
        for k in 1..<path.count where x <= path[k].at {
            let a = path[k - 1], b = path[k]
            let span = b.at - a.at
            return span <= 0 ? b.tenths : a.tenths + (b.tenths - a.tenths) * (x - a.at) / span
        }
        return path[path.count - 1].tenths
    }

    /// Semitones above the start at fraction `u` (0...1) of the note, for rendering and drawing. `ease` rounds the
    /// slides off (0 = the exact linear path, 1 = smoothstep per leg).
    static func glideSemis(_ legs: [Int], at u: Double, ease: Double = 0) -> Double {
        guard !legs.isEmpty else { return 0 }
        let path = glidePath(legs)
        let x = max(0, min(1000, u * 1000))
        for k in 1..<path.count where x <= Double(path[k].at) {
            let a = path[k - 1], b = path[k]
            let span = Double(b.at - a.at)
            guard span > 0 else { return Double(b.tenths) / 10 }
            var f = (x - Double(a.at)) / span
            f = f * (1 - ease) + f * f * (3 - 2 * f) * ease
            return (Double(a.tenths) + Double(b.tenths - a.tenths) * f) / 10
        }
        return Double(path[path.count - 1].tenths) / 10
    }

    /// Lowest / highest point of the path, semitones from the start.
    static func glideExtent(_ legs: [Int]) -> (lo: Int, hi: Int) {
        var v = 0, lo = 0, hi = 0
        for leg in legs { v += max(-40, min(40, leg)); lo = min(lo, v); hi = max(hi, v) }
        return (lo, hi)
    }

    // MARK: Templates + phrases

    struct Template: Equatable {
        var bpm: Int
        /// The round's one syllable (`SingItBackSyllable.all` index).
        var syllable: Int
        /// All notes, the glide last.
        var starts: [Int]
        var lengths: [Int]
        /// Contour shape of the melody notes: a level 0...1000 per note, realised per seat in semitones.
        var levels: [Int]
        var slides: [Bool]
        /// Per melody note: repeat the previous note's pitch ("la la").
        var repeats: [Bool]
        /// Where the glide starts in the melody's range (0...1000).
        var glideLevel: Int
        /// The glide's legs (signed semitones; each seat adds -1...+1 per leg).
        var legs: [Int]
    }

    static func template(seed: MatchSeed, round: Int) -> Template {
        let r = max(0, min(rounds - 1, round))
        let spec = specs[r]
        var rng = SeededRandom(seed: seed, stream: 0x51_4700 + UInt64(r))
        let bpm = rng.int(in: spec.bpm)
        let n = spec.count

        // Rhythm: eighths and quarters (later rounds add dotted pairs), the held notes ("la la LAAAA"), a rest in
        // R2 / R3, a breath, then the glide.
        var lengths: [Int] = (0..<n).map { _ in rng.pick(r == 0 ? [2, 2, 4] : [2, 2, 3, 4]) }
        // Dotted values come in pairs (3+1 would be too fast), so a 3 is followed by a note that re-aligns the beat.
        for i in 0..<n where lengths[i] == 3 { if i + 1 < n { lengths[i + 1] = lengths[i + 1] == 3 ? 3 : 5 } else { lengths[i] = 4 } }
        var held = Array(1..<n)
        rng.shuffle(&held)
        for (k, i) in held.prefix(spec.longNotes).enumerated() {
            lengths[i] = r == 0 ? 6 : (k == 0 ? rng.pick([6, 8]) : 6)
            if r == 2 && k == 0 { lengths[i] = 8 }
        }
        let restAt = r == 0 ? -1 : 2 + rng.int(n - 2)
        // Too long: shorten the quarters / dotted notes from the end (the held notes stay).
        var guardCount = 0
        while lengths.reduce(0, +) + (restAt >= 0 ? 2 : 0) > spec.maxTicks && guardCount < 2 * n {
            guardCount += 1
            if let i = (0..<n).reversed().first(where: { (3...5).contains(lengths[$0]) }) {
                lengths[i] = 2
                if i > 0 && lengths[i - 1] == 3 { lengths[i - 1] = 2 }
                if i + 1 < n && lengths[i + 1] == 5 { lengths[i + 1] = 2 }
            } else { break }
        }
        var starts: [Int] = []
        var t = 0
        for i in 0..<n {
            if i == restAt { t += 2 }
            starts.append(t)
            t += lengths[i]
        }
        // A breath, then the long glide.
        t += 2
        starts.append(t)
        let ms = rng.int(in: spec.glideMs)
        lengths.append(max(8, (ms * bpm + 7500) / 15000))

        // Melody contour: funny shapes with big jumps.
        var levels = [Int](repeating: 0, count: n)
        let shape = rng.int(6)
        for i in 0..<n {
            let x = n > 1 ? i * 1000 / (n - 1) : 0
            switch shape {
            case 0: levels[i] = i % 2 == 0 ? 120 + x / 6 : 750 + x / 5 - 50          // zigzag, getting wider
            case 1: levels[i] = i == n - 1 ? 0 : x * 9 / 10 + 100                       // rocket up, then a drop
            case 2: levels[i] = i == n - 1 ? 1000 : 900 - x * 8 / 10                     // dive down, then a squeak
            case 3: levels[i] = 1000 - (2 * x - 1000) * (2 * x - 1000) / 1000           // arch
            case 4: levels[i] = i % 2 == 0 ? 0 : 1000 - (i % 4 == 1 ? 0 : 300)           // yodel: big jumps
            default: levels[i] = (2 * x - 1000) * (2 * x - 1000) / 1000                // valley: high, low, high
            }
            levels[i] = max(0, min(1000, levels[i] + rng.int(in: -120...120)))
        }
        // Slides on the biggest jump(s) of R2/R3.
        var slides = [Bool](repeating: false, count: n + 1)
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
        // The glide: up to a squeak or down to a growl; R3 does both (mostly up first).
        let up = r == 2 ? rng.chance(0.6) : rng.chance(0.5)
        let size = rng.int(in: spec.legSize)
        let legs = spec.legs == 2 ? [up ? size : -size, (up ? -1 : 1) * (size + rng.int(in: 3...5))] : [up ? size : -size]
        let glideLevel = spec.legs == 2 ? (up ? rng.int(in: 300...600) : rng.int(in: 450...750))
                                        : (up ? rng.int(in: 100...400) : rng.int(in: 600...900))
        let syllable = syllables(seed: seed)[r]
        return Template(bpm: bpm, syllable: syllable, starts: starts, lengths: lengths, levels: levels, slides: slides,
                        repeats: repeats, glideLevel: glideLevel, legs: legs)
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

        // The glide: this seat's start point and leg sizes (+-1).
        let g0 = max(0, min(range, (tpl.glideLevel * range + 500) / 1000 + rng.int(in: -1...1)))
        let legs = tpl.legs.map { $0 + ($0 > 0 ? 1 : -1) * rng.int(in: -1...1) }
        // The lowest point of the whole phrase (the glide included) is semitone 0.
        let ext = glideExtent(legs)
        let low = min(0, g0 + ext.lo)
        let top = max(range, g0 + ext.hi) - low

        let root = 60 - top / 2 + rng.int(in: -2...2)
        var notes = (0..<n).map { i in
            SingItBackNote(syllable: tpl.syllable, semi: semis[i] - low, start: tpl.starts[i], length: tpl.lengths[i],
                           slide: tpl.slides[i])
        }
        notes.append(SingItBackNote(syllable: tpl.syllable, semi: g0 - low, start: tpl.starts[n], length: tpl.lengths[n],
                                    slide: false, legs: legs))
        return SingItBackPhrase(round: r, bpm: tpl.bpm, root: root, notes: notes)
    }
}
