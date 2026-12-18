import Foundation

/// Scores a recording (`SingItBackFeatures`) against the target phrase. DETERMINISTIC: integers only, so the friend's
/// phone recomputes exactly the same score from the features in the Move.
///
/// 1. Alignment: every sung note may match at most one target note, in order (a dynamic-programming alignment that
///    maximises the score), within 700 ms of where the note was due. Tried for every global time offset that lines
///    one sung note up with one target note (-600...+1500 ms: starting a bit late after the count-in isn't a
///    rhythm mistake); per offset the key shift is the median pitch difference of the matched (non-glide) notes
///    (first aligned on rhythm + sound, then again with pitch). The best total wins.
/// 2. Per target note (unmatched = 0 everywhere):
///    - PITCH (55 %): error after the key shift, in tenths of a semitone: <= 0.5 st -> full, >= 3 st -> 0, linear.
///      Transposition-invariant: a deep voice an octave (or a fifth) under the demo key scores the same.
///    - RHYTHM (30 %): onset error after the global offset: <= 120 ms -> full, >= 500 ms -> 0, linear.
///    - SOUND (15 %, "words"): the sung VOWEL class (ee / eh / ah / oh / oo) vs the syllable's: same -> full,
///      neighbour on the vowel chain -> 35 %, else 0. Consonants (b, d, m, l...) are NOT judged: they are too short
///      and too device/mic dependent to classify reliably; the vowel carries the sound you hear in a sung syllable.
/// 3. The GLIDE (the long slide that ends the phrase) counts as 3 notes (a double glide as 4). Its pitch points come
///    from the sung 50 ms CONTOUR along the glide (`glide`), not from one note pitch: how closely it follows the path
///    (direction + shape, +-150 ms of slack, its own key within +-2 st), times how much of each leg's RANGE was
///    covered (<= 30 % -> 0, >= 70 % -> full; both from-start-to-end AND the net gradual travel along the leg, so a
///    straight held note — at the start, the end or with a scoop into it — gets nothing) times SMOOTHNESS (jumps of
///    > 2.5 st in 50 ms or breaks in the voice inside it: one is free, every further one costs 30 %; moving back
///    against the leg by more than a quarter of the way forward costs too, as much back as forward = 0). Even when the glide isn't
///    found as its own note (sung legato from the note before) the contour still earns its pitch points. A glide that
///    was found is judged from where it was actually started (late = a rhythm slip, not a pitch one) or in the
///    phrase's timing, whichever fits better.
/// 4. Extra sung notes inside the phrase (spamming syllables to fish for matches) beyond a small allowance
///    (max(1, notes/4)) scale every sub-score down by 7% each (at most to 50%). A piece within 1.5 semitones of the
///    matched note before or after it is a fragment (a held note heard in parts, an echo), and pieces inside the
///    glide are the glide: not extra notes.
/// 5. A flat line (a monotone: the syllables talked or droned on one pitch) keeps only part of its pitch points
///    (`melodyFactor`: the sung spread vs the tune's spread, 40...100 %).
/// 6. Rhythm and sound only count fully on notes sung roughly in tune (`pitchGate`): a note more than 1.75 st off
///    keeps a falling share of its rhythm + sound points in the total (30 % at >= 3 st). The rhythm / sound
///    sub-scores shown are the plain ones.
/// Sub-scores and total are 0...100; total = (55 * pitch + 30 * gated rhythm + 15 * gated sound) / 100.
enum SingItBackScore {
    struct NoteResult: Equatable {
        /// Index into the features' notes, -1 = missed (a glide may still have pitch points from the contour).
        var sung: Int
        /// Signed pitch error after the key shift, tenths of a semitone (+ = sharp); a glide: its median error.
        var pitchError: Int
        /// Signed onset error after the offset, ms (+ = late); 0 when missed.
        var timing: Int
        /// Sung vowel (`SingItBackVowel.rawValue`), -1 = missed / unknown.
        var vowel: Int
        /// Points 0...1000 each (`words` = the sound).
        var pitch: Int, rhythm: Int, words: Int
        static let missed = NoteResult(sung: -1, pitchError: 0, timing: 0, vowel: -1, pitch: 0, rhythm: 0, words: 0)
    }

    struct Result: Equatable {
        /// `words` = the SOUND sub-score (the vowel).
        var total: Int, pitch: Int, rhythm: Int, words: Int
        /// The glide's pitch points 0...100 (-1 = the phrase has no glide).
        var glide: Int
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
    /// Weights of the total (percent).
    static let pitchWeight = 55, rhythmWeight = 30, soundWeight = 15

    /// How many plain notes a target counts as (the glide is the punchline).
    static func weight(_ note: SingItBackNote) -> Int { note.legs.isEmpty ? 1 : (note.legs.count == 1 ? 3 : 4) }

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

    /// How much of a note's rhythm and sound points count in the TOTAL (permille), from its pitch points: full from
    /// 500 pitch points (<= 1.75 st off), down to 30 % for a note nowhere near the tune. Reading the syllables out in
    /// rhythm on one speaking pitch (or any other non-singing) is not singing it back.
    static func pitchGate(_ pitchPoints: Int) -> Int { min(1000, 300 + pitchPoints * 7 / 5) }

    static func wordPoints(target: Int, sung: Int) -> Int {
        guard (0...4).contains(sung) else { return 0 }
        let d = target > sung ? target - sung : sung - target
        return d == 0 ? 1000 : (d == 1 ? 350 : 0)
    }

    private struct Target { let on: Int; let p: Int; let v: Int; let end: Int; let w: Int; let glide: Bool }
    private struct Sung { let on: Int; let p: Int; let v: Int; let dur: Int }

    private static func clamp(_ x: Int, _ lo: Int, _ hi: Int) -> Int { x < lo ? lo : (x > hi ? hi : x) }

    private static func lowerMedian(_ v: [Int]) -> Int? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s[(s.count - 1) / 2]
    }

    /// Floor division (contour indices for negative times).
    private static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    /// The sung contour, sanitised (hostile values never trap).
    struct Contour {
        let start: Int, base: Int
        let levels: [Int]
        init(_ f: SingItBackFeatures) {
            start = clamp(f.contourStart, -100_000, 100_000)
            base = clamp(f.contourBase, 0, 2000)
            levels = f.contour.prefix(SingItBackFeatures.maxContour).map { clamp($0, 0, SingItBackFeatures.contourLevels) }
        }
        /// Sung pitch (tenths) of step k, nil = silent / outside.
        func at(_ k: Int) -> Int? { k >= 0 && k < levels.count && levels[k] > 0 ? base + (levels[k] - 1) * 5 : nil }
    }

    struct GlideResult: Equatable {
        /// 0...1000: follow * range * smooth.
        var points: Int
        /// The glide's own key vs the phrase key (median error, tenths).
        var error: Int
        var follow: Int, range: Int, smooth: Int
    }

    /// How well the sung contour performs target note `i`'s glide (`offset` ms late, `shift` tenths higher).
    static func glide(_ c: Contour, phrase: SingItBackPhrase, note i: Int, offset: Int, shift: Int) -> GlideResult {
        let none = GlideResult(points: 0, error: 0, follow: 0, range: 0, smooth: 0)
        guard phrase.notes.indices.contains(i), phrase.notes[i].isGlide, !c.levels.isEmpty else { return none }
        let step = SingItBackFeatures.contourStepMs
        let on = phrase.onsetMs(i), len = max(step, phrase.lengthMs(i))
        let legs = phrase.notes[i].legs
        let p0 = phrase.pitchTenths(i) + shift
        /// Contour step at phrase time `ms`.
        func index(_ ms: Int) -> Int { floorDiv(ms + offset - c.start, step) }
        // The contour around the glide, octave slips folded (a tracker slip or a yodel flip is not a jump of the line):
        // a pitch within 4 st of the target at its time stays; any other that jumped > 9 st from the one before (the
        // first: from the glide's pitch span — a note held at the glide's END pitch is inside it, never folded down an
        // octave into a fake rise) moves by octaves toward it. A held note never gets folded into a glide.
        let path = SingItBackPhrases.glidePath(legs)
        let spanLo = p0 + (path.map(\.tenths).min() ?? 0), spanHi = p0 + (path.map(\.tenths).max() ?? 0)
        let kLo = index(on - 300), kHi = index(on + len + 500)
        var folded = [Int?](repeating: nil, count: kHi - kLo + 1)
        var prev: Int?
        for k in kLo...kHi {
            guard var v = c.at(k) else { continue }
            let ms = (k - kLo) * step + step / 2 - 300           // ~ ms from the glide's start
            let target = p0 + SingItBackPhrases.glideOffset(legs, permille: ms * 1000 / len)
            if abs(v - target) > 40 {
                let ref = prev ?? clamp(v, spanLo, spanHi)
                while v - ref > 90 { v -= 120 }
                while ref - v > 90 { v += 120 }
            }
            folded[k - kLo] = v
            prev = v
        }
        func at(_ k: Int) -> Int? { k >= kLo && k <= kHi ? folded[k - kLo] : nil }
        /// Step k as the median with its voiced neighbours (kills one-step blips); nil when k is silent.
        func smoothed(_ k: Int) -> Int? {
            guard let v = at(k) else { return nil }
            let n = [at(k - 1), v, at(k + 1)].compactMap { $0 }.sorted()
            return n.count == 3 ? n[1] : v
        }

        // FOLLOW: each 50 ms of the glide vs the closest sung pitch within +-150 ms.
        let samples = max(1, len / step)
        var errs: [Int?] = []
        for j in 0..<samples {
            let t = on + step / 2 + step * j
            let target = p0 + SingItBackPhrases.glideOffset(legs, permille: (t - on) * 1000 / len)
            let k0 = index(t)
            var best: Int?
            for k in (k0 - 3)...(k0 + 3) {
                guard let s = at(k) else { continue }
                let e = s - target
                if best == nil || abs(e) < abs(best!) { best = e }
            }
            errs.append(best)
        }
        let voiced = errs.compactMap { $0 }
        guard !voiced.isEmpty else { return none }
        let local = clamp(lowerMedian(voiced) ?? 0, -20, 20)
        var follow = 0
        for e in voiced {
            let a = abs(e - local)
            follow += a <= 10 ? 1000 : (a >= 40 ? 0 : (40 - a) * 1000 / 30)
        }
        follow /= samples

        // RANGE: per leg, the sung rise (fall) from around its start to around its end vs the leg's size — and the
        // line must really travel it gradually along the leg: the net movement the right way in small steps (jumps
        // left out) counts too, so a straight note with a scoop into it (or a jump from the note before) is no glide.
        let lo = on, hi = on + len + 200
        var rangeSum = 0, forward = 0, back = 0
        for (k, leg) in legs.enumerated() where 2 + 2 * k < path.count {
            let ta = on + path[1 + 2 * k].at * len / 1000, tb = on + path[2 + 2 * k].at * len / 1000
            let up = leg > 0
            // How far the line moves the right way along the leg, and how far back (vibrato barely; jumps of music do).
            var legForward = 0, legBack = 0
            for q in index(ta)..<index(tb) {
                guard let a = smoothed(q), let b = smoothed(q + 1), abs(b - a) <= 25 else { continue }   // jumps: see breaks
                let d = up ? b - a : a - b
                if d > 0 { legForward += d } else { legBack -= d }
            }
            forward += legForward
            back += legBack
            var from: Int?, to: Int?
            for q in index(max(lo, ta - 250))...index(min(hi, ta + 150)) {
                guard let s = smoothed(q) else { continue }
                from = from.map { up ? min($0, s) : max($0, s) } ?? s
            }
            for q in index(max(lo, tb - 150))...index(min(hi, tb + 350)) {
                guard let s = smoothed(q) else { continue }
                to = to.map { up ? max($0, s) : min($0, s) } ?? s
            }
            guard let from, let to else { continue }
            let size = max(10, abs(leg) * 10)
            let q = min(up ? to - from : from - to, legForward - legBack) * 1000 / size
            rangeSum += q <= 300 ? 0 : (q >= 700 ? 1000 : (q - 300) * 1000 / 400)
        }
        let range = rangeSum / max(1, legs.count)

        // SMOOTH: no big jumps or breaks inside it.
        var breaks = 0, gap = 0
        var last: Int?
        for q in index(on)...index(on + len) {
            guard let s = at(q) else { if last != nil { gap += 1 }; continue }
            if let p = last {
                if abs(s - p) > 25 { breaks += 1 }
                if gap >= 2 { breaks += 1 }
            }
            last = s
            gap = 0
        }
        // One is free (a voice crack, a tracker blip); every further one costs 30 % (music / chopped notes: ~0). And
        // the line must mostly keep going the leg's way: moving back by more than a quarter of the way forward costs
        // (as much back as forward = 0).
        let ratio = forward > 0 ? back * 1000 / forward : 1000
        let direction = ratio <= 250 ? 1000 : max(0, 1000 - (ratio - 250) * 4 / 3)
        let smooth = (breaks <= 1 ? 1000 : max(0, 1000 - 300 * (breaks - 1))) * direction / 1000
        return GlideResult(points: follow * range / 1000 * smooth / 1000, error: local, follow: follow, range: range, smooth: smooth)
    }

    static func score(_ features: SingItBackFeatures, phrase: SingItBackPhrase) -> Result {
        let targets = phrase.notes.indices.map {
            Target(on: phrase.onsetMs($0), p: phrase.alignTenths($0), v: phrase.notes[$0].vowel.rawValue,
                   end: phrase.onsetMs($0) + phrase.lengthMs($0), w: weight(phrase.notes[$0]), glide: phrase.notes[$0].isGlide)
        }
        // Sanitise (hostile features never trap: every value is clamped before any arithmetic).
        let sung = features.notes.prefix(SingItBackFeatures.maxNotes).map {
            Sung(on: clamp($0.on, -100_000, 100_000), p: clamp($0.p, 0, 2000), v: clamp($0.v, -1, 4), dur: clamp($0.dur, 0, 100_000))
        }
        let contour = Contour(features)
        let n = targets.count, m = sung.count
        let hasGlide = targets.contains { $0.glide }
        var best = Result(total: 0, pitch: 0, rhythm: 0, words: 0, glide: hasGlide ? 0 : -1,
                          notes: Array(repeating: .missed, count: n), shift: 0, offset: 0, extras: 0, permille: 0)
        guard n > 0, m > 0 else { return best }
        let totalWeight = targets.reduce(0) { $0 + $1.w }

        func value(_ i: Int, _ j: Int, offset: Int, shift: Int, withPitch: Bool) -> Int? {
            let t = targets[i], s = sung[j]
            let dt = s.on - offset - t.on
            guard dt >= -maxTimingMs, dt <= maxTimingMs else { return nil }
            var v = rhythmPoints(dt) + wordPoints(target: t.v, sung: s.v)
            // The glide is matched to the note that STARTS it (its pitch is judged from the contour; a glide heard in
            // pieces has pieces at every pitch along it).
            if withPitch { v += t.glide ? 2 * rhythmPoints(dt) : (s.p > 0 ? 2 * pitchPoints(s.p - shift - t.p) : 0) }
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

        /// The key shift of an alignment: the median pitch difference of the matched notes (the glide only when
        /// nothing else matched).
        func keyShift(_ pairs: [(Int, Int)]) -> Int? {
            let plain = pairs.filter { !targets[$0.0].glide }
            return lowerMedian((plain.isEmpty ? pairs : plain).compactMap { sung[$0.1].p > 0 ? sung[$0.1].p - targets[$0.0].p : nil })
        }

        /// Permille kept of the pitch points when the sung line is much flatter than the tune (a monotone: talking the
        /// syllables, droning one note). Compares the spread (highest - lowest) of the matched sung notes with the
        /// targets' spread; a sung note 9+ st off its target is octave-folded first (an octave slip doesn't make a
        /// drone a tune). Spread >= half the tune's -> 1000; <= 15 % -> 400; linear between. Only for >= 3 pitched
        /// matches spanning >= 3 st. The glide has its own guard (range).
        func melodyFactor(_ pairs: [(Int, Int)], shift: Int) -> Int {
            var tLo = Int.max, tHi = Int.min, sLo = Int.max, sHi = Int.min, count = 0
            for (i, j) in pairs where sung[j].p > 0 && !targets[i].glide {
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
            var gr = 0, gw = 0      // rhythm / sound points gated by the note's pitch (see `pitchGate`)
            var glidePoints = 0, glideWeight = 0
            let melody = melodyFactor(pairs, shift: shift)
            var matched = [Int](repeating: -1, count: n)
            for (i, j) in pairs { matched[i] = j; used[j] = true }
            for i in 0..<n {
                let t = targets[i]
                var r = NoteResult.missed
                let j = matched[i]
                if t.glide {
                    // Judged from where it was actually started (a late glide is a rhythm slip, not a pitch one), or
                    // in the phrase's timing when that fits better (its start was smeared into the note before).
                    var g = glide(contour, phrase: phrase, note: i, offset: offset, shift: shift)
                    if j >= 0, sung[j].on - t.on != offset {
                        let own = glide(contour, phrase: phrase, note: i, offset: sung[j].on - t.on, shift: shift)
                        if own.points > g.points { g = own }
                    }
                    r.pitch = g.points
                    r.pitchError = g.error
                    glidePoints += g.points * t.w; glideWeight += t.w
                }
                if j >= 0 {
                    let s = sung[j]
                    let dt = s.on - offset - t.on
                    r.sung = j
                    r.timing = dt
                    r.vowel = s.v
                    r.rhythm = rhythmPoints(dt)
                    r.words = wordPoints(target: t.v, sung: s.v)
                    if !t.glide {
                        r.pitchError = s.p > 0 ? s.p - shift - t.p : 0
                        r.pitch = s.p > 0 ? pitchPoints(r.pitchError) * melody / 1000 : 0
                    }
                }
                notes[i] = r
                sp += r.pitch * t.w; sr += r.rhythm * t.w; sw += r.words * t.w
                let gate = pitchGate(r.pitch)
                gr += r.rhythm * gate / 1000 * t.w; gw += r.words * gate / 1000 * t.w
            }
            // Extra notes sung inside the phrase (100 ms or longer). A piece at the pitch of the matched note just before
            // or after it (a held note heard in parts, its echo), or a piece of the glide, is not an extra note.
            let lo = targets[0].on + offset - 300, hi = targets[n - 1].end + offset + 300
            var extras = 0
            for j in 0..<m where !used[j] && sung[j].dur >= 100 && sung[j].on >= lo && sung[j].on <= hi {
                if targets.contains(where: { $0.glide && sung[j].on >= $0.on + offset - 150 && sung[j].on <= $0.end + offset + 300 }) { continue }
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
            func sub(_ s: Int) -> Int { (s * factor / 1000 / totalWeight + 5) / 10 }      // 0...100
            let permille = (pitchWeight * sp + rhythmWeight * gr + soundWeight * gw) / 100 * factor / 1000 / totalWeight
            return Result(total: (permille + 5) / 10, pitch: sub(sp), rhythm: sub(sr), words: sub(sw),
                          glide: glideWeight > 0 ? (glidePoints / glideWeight + 5) / 10 : -1, notes: notes,
                          shift: shift, offset: offset, extras: extras, permille: permille)
        }

        var offsets: Set<Int> = [0]
        for t in targets { for s in sung { offsets.insert(clamp(s.on - t.on, offsetRange.lowerBound, offsetRange.upperBound)) } }
        var tried = false
        for offset in offsets.sorted() {
            let first = align(offset: offset, shift: 0, withPitch: false)
            guard !first.isEmpty else { continue }
            let k1 = keyShift(first) ?? 0
            let pairs = align(offset: offset, shift: k1, withPitch: true)
            guard !pairs.isEmpty else { continue }
            let k2 = keyShift(pairs) ?? k1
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
