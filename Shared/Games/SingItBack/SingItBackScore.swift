import Foundation

/// Scores a recording (`SingItBackFeatures`) against the target phrase. DETERMINISTIC: integers only, so the friend's
/// phone recomputes exactly the same score from the features in the Move.
///
/// 1. Alignment: every sung note may match at most one target note, in order (a dynamic-programming alignment that
///    maximises the score), within 700 ms of where the note was due. Tried for every global time offset that lines
///    one sung note up with one target note (-600...+1500 ms: starting a bit late after the count-in isn't a
///    rhythm mistake); per offset the key shift is the median pitch difference of the matched notes (first aligned
///    on rhythm + words, then again with pitch). The best total wins.
/// 2. Per target note (unmatched = 0 everywhere):
///    - PITCH (50%): error after the key shift, in tenths of a semitone: <= 0.5 st -> full, >= 3 st -> 0, linear.
///      Transposition-invariant: a deep voice an octave (or a fifth) under the demo key scores the same.
///    - RHYTHM (25%): onset error after the global offset: <= 120 ms -> full, >= 500 ms -> 0, linear.
///    - WORDS (25%): the sung VOWEL class (ee / eh / ah / oh / oo) vs the syllable's: same -> full, neighbour on the
///      vowel chain -> 35%, else 0. Consonants (b, d, k, m, l, r...) are NOT judged: they are too short and too
///      device/mic dependent to classify reliably; the vowel carries the "word" you hear in a sung syllable.
/// 3. Extra sung notes inside the phrase (spamming syllables to fish for matches) beyond a small allowance
///    (max(1, notes/4)) scale every sub-score down by 7% each (at most to 50%). A piece within 1.5 semitones of the
///    matched note before or after it is a fragment (a held note heard in parts, an echo), not an extra note.
/// 4. A flat line (a monotone: the words talked or droned on one pitch) keeps only part of its pitch points
///    (`melodyFactor`: the sung spread vs the tune's spread, 40...100 %).
/// 5. Words and rhythm only count fully on notes sung roughly in tune (`pitchGate`): a note more than 1.75 st off
///    keeps a falling share of its rhythm + words points in the total (30 % at >= 3 st). The rhythm / words
///    sub-scores shown are the plain ones.
/// Sub-scores and total are 0...100; total = (2 * pitch + gated rhythm + gated words) / 4.
enum SingItBackScore {
    struct NoteResult: Equatable {
        /// Index into the features' notes, -1 = missed.
        var sung: Int
        /// Signed pitch error after the key shift, tenths of a semitone (+ = sharp); 0 when missed.
        var pitchError: Int
        /// Signed onset error after the offset, ms (+ = late); 0 when missed.
        var timing: Int
        /// Sung vowel (`SingItBackVowel.rawValue`), -1 = missed / unknown.
        var vowel: Int
        /// Points 0...1000 each.
        var pitch: Int, rhythm: Int, words: Int
        static let missed = NoteResult(sung: -1, pitchError: 0, timing: 0, vowel: -1, pitch: 0, rhythm: 0, words: 0)
    }

    struct Result: Equatable {
        var total: Int, pitch: Int, rhythm: Int, words: Int
        var notes: [NoteResult]
        /// Sung key minus the demo key, tenths of a semitone.
        var shift: Int
        /// Sung phrase start minus the due time, ms.
        var offset: Int
        /// Sung notes inside the phrase that match no target note.
        var extras: Int
        /// Internal comparison key (permille total).
        var permille: Int
    }

    static let maxTimingMs = 700
    static let offsetRange = -600...1500

    static func pitchPoints(_ errTenths: Int) -> Int {
        let e = errTenths < 0 ? (errTenths < -100_000 ? 100_000 : -errTenths) : errTenths
        if e <= 5 { return 1000 }
        if e >= 30 { return 0 }
        return (30 - e) * 40
    }

    static func rhythmPoints(_ ms: Int) -> Int {
        let a = ms < 0 ? (ms < -100_000 ? 100_000 : -ms) : ms
        if a <= 120 { return 1000 }
        if a >= 500 { return 0 }
        return (500 - a) * 1000 / 380
    }

    /// How much of a note's rhythm and words points count in the TOTAL (permille), from its pitch points: full from
    /// 500 pitch points (<= 1.75 st off), down to 30 % for a note nowhere near the tune. Reading the words out in
    /// rhythm on one speaking pitch (or any other non-singing) is not singing it back.
    static func pitchGate(_ pitchPoints: Int) -> Int { min(1000, 300 + pitchPoints * 7 / 5) }

    static func wordPoints(target: Int, sung: Int) -> Int {
        guard (0...4).contains(sung) else { return 0 }
        let d = target > sung ? target - sung : sung - target
        return d == 0 ? 1000 : (d == 1 ? 350 : 0)
    }

    private struct Target { let on: Int; let p: Int; let v: Int; let end: Int }
    private struct Sung { let on: Int; let p: Int; let v: Int; let dur: Int }

    private static func clamp(_ x: Int, _ lo: Int, _ hi: Int) -> Int { x < lo ? lo : (x > hi ? hi : x) }

    private static func lowerMedian(_ v: [Int]) -> Int? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s[(s.count - 1) / 2]
    }

    static func score(_ features: SingItBackFeatures, phrase: SingItBackPhrase) -> Result {
        let targets = phrase.notes.indices.map {
            Target(on: phrase.onsetMs($0), p: phrase.pitchTenths($0), v: phrase.notes[$0].vowel.rawValue,
                   end: phrase.onsetMs($0) + phrase.lengthMs($0))
        }
        // Sanitise (hostile features never trap: every value is clamped before any arithmetic).
        let sung = features.notes.prefix(SingItBackFeatures.maxNotes).map {
            Sung(on: clamp($0.on, -100_000, 100_000), p: clamp($0.p, 0, 2000), v: clamp($0.v, -1, 4), dur: clamp($0.dur, 0, 100_000))
        }
        let n = targets.count, m = sung.count
        var best = Result(total: 0, pitch: 0, rhythm: 0, words: 0, notes: Array(repeating: .missed, count: n),
                          shift: 0, offset: 0, extras: 0, permille: 0)
        guard n > 0, m > 0 else { return best }

        func value(_ i: Int, _ j: Int, offset: Int, shift: Int, withPitch: Bool) -> Int? {
            let t = targets[i], s = sung[j]
            let dt = s.on - offset - t.on
            guard dt >= -maxTimingMs, dt <= maxTimingMs else { return nil }
            var v = rhythmPoints(dt) + wordPoints(target: t.v, sung: s.v)
            if withPitch, s.p > 0 { v += 2 * pitchPoints(s.p - shift - t.p) }
            return v
        }

        /// Monotone alignment maximising the summed value. Returns (target, sung) pairs in order.
        func align(offset: Int, shift: Int, withPitch: Bool) -> [(Int, Int)] {
            let w = m + 1
            var table = [Int](repeating: 0, count: (n + 1) * w)
            var move = [UInt8](repeating: 0, count: (n + 1) * w)
            for i in 1...n {
                for j in 1...m {
                    var b = table[(i - 1) * w + j], c: UInt8 = 1
                    if table[i * w + j - 1] > b { b = table[i * w + j - 1]; c = 2 }
                    if let v = value(i - 1, j - 1, offset: offset, shift: shift, withPitch: withPitch), v > 0,
                       table[(i - 1) * w + j - 1] + v > b {
                        b = table[(i - 1) * w + j - 1] + v; c = 3
                    }
                    table[i * w + j] = b; move[i * w + j] = c
                }
            }
            var pairs: [(Int, Int)] = []
            var i = n, j = m
            while i > 0 && j > 0 {
                switch move[i * w + j] {
                case 3: pairs.append((i - 1, j - 1)); i -= 1; j -= 1
                case 2: j -= 1
                default: i -= 1
                }
            }
            return pairs.reversed()
        }

        /// Permille kept of the pitch points when the sung line is much flatter than the tune (a monotone: talking the
        /// words, droning one note). Compares the spread (highest - lowest) of the matched sung notes with the targets'
        /// spread; a sung note 9+ st off its target is octave-folded first (an octave slip doesn't make a drone a
        /// tune). Spread >= half the tune's -> 1000; <= 15 % -> 400; linear between. Only for >= 3 pitched matches
        /// spanning >= 3 st.
        func melodyFactor(_ pairs: [(Int, Int)], shift: Int) -> Int {
            var tLo = Int.max, tHi = Int.min, sLo = Int.max, sHi = Int.min, count = 0
            for (i, j) in pairs where sung[j].p > 0 {
                let tp = targets[i].p
                var e = sung[j].p - shift - tp
                while e > 90 { e -= 120 }
                while e < -90 { e += 120 }
                tLo = min(tLo, tp); tHi = max(tHi, tp); sLo = min(sLo, tp + e); sHi = max(sHi, tp + e)
                count += 1
            }
            guard count >= 3, tHi - tLo >= 30 else { return 1000 }
            let ratio = (sHi - sLo) * 1000 / (tHi - tLo)           // permille of the tune's spread
            if ratio >= 500 { return 1000 }
            if ratio <= 150 { return 400 }
            return 400 + (ratio - 150) * 600 / 350
        }

        func evaluate(_ pairs: [(Int, Int)], offset: Int, shift: Int) -> Result {
            var notes = Array(repeating: NoteResult.missed, count: n)
            var used = [Bool](repeating: false, count: m)
            var sp = 0, sr = 0, sw = 0
            var gr = 0, gw = 0      // rhythm / words points gated by the note's pitch (see `pitchGate`)
            let melody = melodyFactor(pairs, shift: shift)
            for (i, j) in pairs {
                let t = targets[i], s = sung[j]
                used[j] = true
                let pe = s.p > 0 ? s.p - shift - t.p : 0
                let dt = s.on - offset - t.on
                let r = NoteResult(sung: j, pitchError: pe, timing: dt, vowel: s.v,
                                   pitch: s.p > 0 ? pitchPoints(pe) * melody / 1000 : 0, rhythm: rhythmPoints(dt),
                                   words: wordPoints(target: t.v, sung: s.v))
                notes[i] = r
                sp += r.pitch; sr += r.rhythm; sw += r.words
                let gate = pitchGate(r.pitch)
                gr += r.rhythm * gate / 1000; gw += r.words * gate / 1000
            }
            // Extra notes sung inside the phrase (100 ms or longer). A piece at the pitch of the matched note just before
            // or after it (a held note heard in parts, its echo) is not an extra note.
            let lo = targets[0].on + offset - 300, hi = targets[n - 1].end + offset + 300
            var extras = 0
            for j in 0..<m where !used[j] && sung[j].dur >= 100 && sung[j].on >= lo && sung[j].on <= hi {
                var prev = j - 1, next = j + 1
                while prev >= 0 && !used[prev] { prev -= 1 }
                while next < m && !used[next] { next += 1 }
                let p = sung[j].p
                let fragment = p > 0 && ((prev >= 0 && sung[prev].p > 0 && abs(sung[prev].p - p) <= 15) ||
                                         (next < m && sung[next].p > 0 && abs(sung[next].p - p) <= 15))
                if !fragment { extras += 1 }
            }
            let over = max(0, extras - max(1, n / 4))
            let factor = max(500, 1000 - 70 * over)
            func sub(_ s: Int) -> Int { (s * factor / 1000 / n + 5) / 10 }      // 0...100
            let permille = (2 * sp + gr + gw) * factor / 1000 / (4 * n)
            return Result(total: (permille + 5) / 10, pitch: sub(sp), rhythm: sub(sr), words: sub(sw), notes: notes,
                          shift: shift, offset: offset, extras: extras, permille: permille)
        }

        var offsets: Set<Int> = [0]
        for t in targets { for s in sung { offsets.insert(clamp(s.on - t.on, offsetRange.lowerBound, offsetRange.upperBound)) } }
        var tried = false
        for offset in offsets.sorted() {
            let first = align(offset: offset, shift: 0, withPitch: false)
            guard !first.isEmpty else { continue }
            let k1 = lowerMedian(first.compactMap { sung[$0.1].p > 0 ? sung[$0.1].p - targets[$0.0].p : nil }) ?? 0
            let pairs = align(offset: offset, shift: k1, withPitch: true)
            guard !pairs.isEmpty else { continue }
            let k2 = lowerMedian(pairs.compactMap { sung[$0.1].p > 0 ? sung[$0.1].p - targets[$0.0].p : nil }) ?? k1
            let d2 = clamp(lowerMedian(pairs.map { sung[$0.1].on - targets[$0.0].on }) ?? offset,
                           offsetRange.lowerBound, offsetRange.upperBound)
            for o in d2 == offset ? [offset] : [offset, d2] {
                let r = evaluate(pairs, offset: o, shift: k2)
                if !tried || r.permille > best.permille { best = r; tried = true }
            }
        }
        return best
    }
}
