import Foundation

/// One sung note found in a recording (compact, quantized: exact through JSON, small in the URL).
struct SingItBackSungNote: Codable, Equatable {
    /// Vowel onset, ms relative to the phrase start (when the first note was due), multiple of 10.
    var on: Int
    /// Duration, ms (multiple of 10).
    var dur: Int
    /// Sung pitch in tenths of a MIDI semitone (600 = middle C), 0 = no pitch.
    var p: Int
    /// Vowel class (`SingItBackVowel.rawValue`), -1 = unknown.
    var v: Int
    /// Vowel confidence 0...9.
    var c: Int
}

/// What the analyzer hears in a recording. This (not the audio) is what the game sends in its Move; the friend's
/// phone recomputes the score from it with `SingItBackScore` (deterministic, integers only).
struct SingItBackFeatures: Codable, Equatable {
    var notes: [SingItBackSungNote]
    /// Time of `contour[0]`, ms relative to the phrase start (multiple of 10).
    var contourStart: Int
    /// Tenths of a MIDI semitone of contour level 1.
    var contourBase: Int
    /// The sung pitch every `contourStepMs` for the replay drawing: 0 = silent/unvoiced,
    /// 1...63 = `contourBase + (level - 1) * 5` tenths (half-semitone steps over 31 semitones).
    var contour: [Int]

    static let maxNotes = 24
    static let maxContour = 200
    static let contourStepMs = 50
    static let contourLevels = 63
    static let onRange = -3000...15000
    static let durRange = 10...10000
    static let pitchRange = 240...1080          // MIDI 24...108
    static let empty = SingItBackFeatures(notes: [], contourStart: 0, contourBase: 600, contour: [])

    /// Pitch (tenths of a MIDI semitone) of a contour level, nil when silent.
    func contourPitch(_ level: Int) -> Int? { level > 0 ? contourBase + (level - 1) * 5 : nil }

    /// Every field inside the ranges a real recording produces (use in `validate`; never traps).
    var isWellFormed: Bool {
        guard notes.count <= Self.maxNotes, contour.count <= Self.maxContour,
              Self.onRange.contains(contourStart), (0...Self.pitchRange.upperBound).contains(contourBase),
              contour.allSatisfy({ (0...Self.contourLevels).contains($0) }) else { return false }
        var last = Int.min
        for n in notes {
            guard Self.onRange.contains(n.on), Self.durRange.contains(n.dur), n.p == 0 || Self.pitchRange.contains(n.p),
                  (-1...4).contains(n.v), (0...9).contains(n.c), n.on >= last else { return false }
            last = n.on
        }
        return true
    }

    // MARK: - Compact text form (URL-safe base64 alphabet, ~7 chars per note + 1 per contour step)
    //
    // Layout: version(1) contourStart(2) contourBase(2) noteCount(1) notes(7 each: on 2, dur 2, p 2, v*10+c 1) contour(1 each).

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    private static let lookup: [Character: Int] = {
        var d: [Character: Int] = [:]
        for (i, c) in alphabet.enumerated() { d[c] = i }
        return d
    }()
    static let version = 0

    /// Packs well-formed features (values are clamped into their ranges first).
    func packed() -> String {
        var s: [Character] = []
        func put(_ v: Int, _ width: Int) {
            let hi = width == 1 ? 63 : 4095
            let x = v < 0 ? 0 : (v > hi ? hi : v)
            if width == 2 { s.append(Self.alphabet[x >> 6]) }
            s.append(Self.alphabet[x & 63])
        }
        func clamp(_ v: Int, _ r: ClosedRange<Int>) -> Int { v < r.lowerBound ? r.lowerBound : (v > r.upperBound ? r.upperBound : v) }
        put(Self.version, 1)
        put(clamp(contourStart, Self.onRange) / 10 + 300, 2)
        put(clamp(contourBase, 0...Self.pitchRange.upperBound), 2)
        let ns = notes.prefix(Self.maxNotes)
        put(ns.count, 1)
        for n in ns {
            put(clamp(n.on, Self.onRange) / 10 + 300, 2)
            put(clamp(n.dur, Self.durRange) / 10, 2)
            put(n.p == 0 ? 0 : clamp(n.p, Self.pitchRange), 2)
            put((n.v < 0 || n.v > 4 ? 5 : n.v) * 10 + clamp(n.c, 0...9), 1)
        }
        for c in contour.prefix(Self.maxContour) { put(clamp(c, 0...Self.contourLevels), 1) }
        return String(s)
    }

    /// Parses `packed()` output. Returns nil for anything malformed (hostile input never traps).
    init?(packed text: String) {
        guard text.count <= 1 + 4 + 1 + Self.maxNotes * 7 + Self.maxContour else { return nil }
        var digits: [Int] = []
        digits.reserveCapacity(text.count)
        for ch in text {
            guard let d = Self.lookup[ch] else { return nil }
            digits.append(d)
        }
        var i = 0
        func take(_ width: Int) -> Int? {
            guard i + width <= digits.count else { return nil }
            defer { i += width }
            return width == 1 ? digits[i] : digits[i] << 6 | digits[i + 1]
        }
        guard take(1) == Self.version, let cs = take(2), let cb = take(2), let count = take(1), count <= Self.maxNotes else { return nil }
        var notes: [SingItBackSungNote] = []
        for _ in 0..<count {
            guard let on = take(2), let dur = take(2), let p = take(2), let vc = take(1) else { return nil }
            let v = vc / 10
            notes.append(SingItBackSungNote(on: (on - 300) * 10, dur: dur * 10, p: p, v: v == 5 ? -1 : v, c: vc % 10))
        }
        var contour: [Int] = []
        while let c = take(1) { contour.append(c) }
        self.init(notes: notes, contourStart: (cs - 300) * 10, contourBase: cb, contour: contour)
        guard isWellFormed else { return nil }
    }

    init(notes: [SingItBackSungNote], contourStart: Int, contourBase: Int, contour: [Int]) {
        self.notes = notes; self.contourStart = contourStart; self.contourBase = contourBase; self.contour = contour
    }
}

extension SingItBackFeatures {
    /// A bot's take on `phrase` as features (no audio): `skill` 0...1 sets pitch / timing spread, vowel slips,
    /// missed notes and how much of the glide it manages. Key and start offset are random (the score ignores both).
    /// Deterministic from `rng`.
    static func imitation(of phrase: SingItBackPhrase, skill: Double, rng: inout SeededRandom) -> SingItBackFeatures {
        let s = skill < 0 ? 0 : (skill > 1 ? 1 : skill)
        let key = rng.int(in: -70...70)
        let start = rng.int(in: 0...25) * 10 - 50
        // (note, phrase index, glide scale permille)
        var sung: [(note: SingItBackSungNote, i: Int, scale: Int)] = []
        for i in phrase.notes.indices {
            let glide = phrase.notes[i].isGlide
            if !glide, rng.chance(0.25 * (1 - s)) { continue }                           // missed
            let pitchSpread = 2 + Int(40 * (1 - s))                                        // tenths
            let timeSpread = 2 + Int(30 * (1 - s))                                         // x10 ms
            let on = (phrase.onsetMs(i) + start) / 10 * 10 + 10 * rng.int(in: -timeSpread...timeSpread)
            let dur = max(100, phrase.lengthMs(i) / 10 * 10 - 60)
            var v = phrase.notes[i].vowel.rawValue
            if rng.chance(0.4 * (1 - s)) { v = rng.int(5) }
            let p = phrase.alignTenths(i) + key + rng.int(in: -pitchSpread...pitchSpread)
            // A shaky glider covers less of the slide (and sometimes just holds the note).
            let scale = glide ? (rng.chance(0.3 * (1 - s)) ? 0 : 1000 - rng.int(in: 0...Int(700 * (1 - s)))) : 1000
            sung.append((SingItBackSungNote(on: max(onRange.lowerBound, min(onRange.upperBound, on)), dur: dur,
                                            p: max(pitchRange.lowerBound, min(pitchRange.upperBound, p)), v: v, c: 5 + rng.int(5)), i, scale))
        }
        sung.sort { $0.note.on < $1.note.on }
        let notes = sung.map(\.note)
        // Contour: the notes' pitches at 50 ms steps (a glide follows its path from where it starts).
        let first = notes.first?.on ?? 0
        let cs = (first - 250) / 10 * 10
        var raw: [Int?] = []
        if let last = notes.last {
            var t = cs
            while t < last.on + last.dur && raw.count < maxContour {
                if let k = sung.lastIndex(where: { $0.note.on <= t && t < $0.note.on + $0.note.dur }) {
                    let n = sung[k], i = n.i
                    if phrase.notes[i].isGlide {
                        let u = (t - n.note.on) * 1000 / max(1, n.note.dur)
                        let start = n.note.p - (phrase.alignTenths(i) - phrase.pitchTenths(i)) * n.scale / 1000
                        let wobble = rng.int(in: -Int(8 * (1 - s)) - 1...Int(8 * (1 - s)) + 1)
                        raw.append(start + SingItBackPhrases.glideOffset(phrase.notes[i].legs, permille: u) * n.scale / 1000 + wobble)
                    } else {
                        raw.append(n.note.p)
                    }
                } else {
                    raw.append(nil)
                }
                t += contourStepMs
            }
        }
        let lowest = raw.compactMap { $0 }.min() ?? notes.map(\.p).min() ?? 600
        let base = max(0, lowest - 50)
        let contour = raw.map { p in p.map { max(1, min(contourLevels, ($0 - base) / 5 + 1)) } ?? 0 }
        return SingItBackFeatures(notes: notes, contourStart: max(onRange.lowerBound, cs), contourBase: base, contour: contour)
    }
}
